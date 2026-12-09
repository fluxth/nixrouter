#!/usr/bin/env python3

import os
import argparse
import asyncio
import urllib.request
import ipaddress
from pathlib import Path
import tempfile
import shutil
from ipaddress import IPv4Address, IPv4Network, IPv6Address, IPv6Network
from datetime import datetime, timezone
from dataclasses import dataclass

from typing import Iterator, Literal


ASSERT_EXCLUDED_IPV4 = [
    IPv4Address("9.9.9.9"),
    IPv4Address("149.112.112.112"),
]


ASSERT_EXCLUDED_IPV6 = [
    IPv6Address("2620:fe::fe"),  # 2620:fe::9 is in the same /48 as this one
    IPv6Address("2404:8e00::feed:100"),  # other endpoints are in the same /48
]

IPNetwork = IPv4Network | IPv6Network
IPAddress = IPv4Address | IPv6Address


@dataclass(frozen=True)
class IPCidr:
    value: IPNetwork


@dataclass
class IPRange:
    start: IPAddress
    end: IPAddress


@dataclass(frozen=True)
class LastUpdated:
    value: str


BogonListEntry = IPCidr | IPRange | LastUpdated
SetName = Literal["ipv4_bogons", "ipv6_bogons"]
SetType = Literal["ipv4_addr", "ipv6_addr"]


def fetch_bogon_list(url: str, set_type: SetType) -> Iterator[BogonListEntry]:
    match set_type:
        case "ipv4_addr":
            assert_excluded = ASSERT_EXCLUDED_IPV4
            ip_network = IPv4Network
        case "ipv6_addr":
            assert_excluded = ASSERT_EXCLUDED_IPV6
            ip_network = IPv6Network  # optimization: stock ip_network tries ipv4 first

    last_entry: IPCidr | IPRange | None = None

    with urllib.request.urlopen(url) as response:
        for binary_line in response:
            line = binary_line.decode().strip()

            if len(line) == 0:
                continue

            if line[0] == "#":
                if line.startswith("# last updated"):
                    unix_timestamp = float(
                        line.lstrip("# last updated ").split(" ", maxsplit=1)[0]
                    )
                    timestamp = (
                        datetime.fromtimestamp(
                            timestamp=unix_timestamp, tz=timezone.utc
                        )
                        .isoformat()
                        .replace("+00:00", "Z")
                    )
                    yield LastUpdated(value=timestamp)

                continue

            # verify it actually is a prefix, raises ValueError if not
            network = ip_network(line)

            for excluded in assert_excluded:
                if excluded in network:
                    raise RuntimeError(
                        f"fatal: excluded network found in bogon: {excluded}"
                    )

            match last_entry:
                case None:
                    last_entry = IPCidr(value=network)

                case IPCidr(value=last_network):
                    # optimization: *_address fields are idiomatcally wrong, but faster
                    last_network_end = last_network.broadcast_address
                    network_start = network.network_address

                    if last_network_end + 1 == network_start:
                        last_network_start = last_network.network_address
                        network_end = network.broadcast_address

                        last_entry = IPRange(start=last_network_start, end=network_end)
                    else:
                        yield last_entry
                        last_entry = IPCidr(value=network)

                case IPRange(start=last_network_start, end=last_network_end):
                    # optimization: *_address fields are idiomatcally wrong, but faster
                    network_start = network.network_address

                    if last_network_end + 1 == network_start:
                        network_end = network.broadcast_address

                        last_entry.end = network_end
                    else:
                        yield last_entry
                        last_entry = IPCidr(value=network)

    if last_entry is not None:
        yield last_entry
        last_entry = None

    assert last_entry is None


HEADER = """\
set {set_name} {{
  type {set_type}
  flags interval
  auto-merge

  elements = {{
"""

FOOTER = """\
  }
}
"""


def file_has_update(new: Path, old: Path) -> bool:
    if not old.is_file():
        return True

    with open(new, "r") as new_file, open(old, "r") as old_file:
        while True:
            new_line = new_file.readline()
            old_line = old_file.readline()

            # same eof
            if not new_line and not old_line:
                return False

            # one file ends first
            if not new_line or not old_line:
                return True

            # ignore comments
            if new_line.startswith("#") and old_line.startswith("#"):
                continue

            if new_line != old_line:
                return True


def process_bogon_file(url: str, dest: Path, set_name: SetName, set_type: SetType):
    count = 0
    comments = []

    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as tmp:
        tmp.write(HEADER.format(set_name=set_name, set_type=set_type))

        for entry in fetch_bogon_list(url, set_type):
            match entry:
                case LastUpdated(value=timestamp):
                    comments.append(f"# last updated: {timestamp}")

                case IPCidr(value=network):
                    tmp.write(f"    {network.compressed},\n")
                    count += 1

                case IPRange(start=start, end=end):
                    tmp.write(f"    {start.compressed}-{end.compressed},\n")
                    count += 1

        tmp.write(FOOTER)
        tmp.write(f"# entry count: {count}\n")
        tmp.write("\n".join(comments))
        tmp.write("\n")

        tmp.flush()

        if count == 0:
            raise RuntimeError(f"fatal: got 0 entries from {set_name}")
        else:
            print(f"got {count} entries")

        new_file = Path(tmp.name)

        if file_has_update(new_file, dest):
            shutil.copyfile(new_file, dest)
        else:
            print("same contents, skipping")


def fetch_ipv4_bogons(output_dir: Path):
    print("fetching ipv4 bogons")
    url = "https://team-cymru.org/Services/Bogons/fullbogons-ipv4.txt"
    dest = output_dir / "ipv4_bogons.nft"
    process_bogon_file(url, dest, "ipv4_bogons", "ipv4_addr")


def fetch_ipv6_bogons(output_dir: Path):
    print("fetching ipv6 bogons")
    url = "https://team-cymru.org/Services/Bogons/fullbogons-ipv6.txt"
    dest = output_dir / "ipv6_bogons.nft"
    process_bogon_file(url, dest, "ipv6_bogons", "ipv6_addr")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="fetch the team cymru fullbogons as nft set files"
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path(__file__).parent.parent / "network/nftables/prefixes",
        help="directory to write the set files to (default: %(default)s)",
    )

    args = parser.parse_args()

    fetch_ipv4_bogons(args.output_dir)
    fetch_ipv6_bogons(args.output_dir)
