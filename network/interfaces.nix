{
  config,
  lib,
  ...
}:

let
  constants = import ./constants.nix;
in
{
  # disable default dhcpcd and use systemd-networkd instead
  networking.useDHCP = false;
  networking.useNetworkd = true;

  # NOTE: in a perfect world the forwarding,proxy_ndp ones would be set per
  # interface by networkd and these wouldn't be needed, but we are in a meat
  # world where we have to proxy ndp and ndppd requires these to be set.
  # Reference: https://docs.kernel.org/networking/ip-sysctl.html
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.forwarding" = true;
    "net.ipv6.conf.all.forwarding" = true;

    "net.ipv4.conf.all.arp_filter" = true;
    "net.ipv4.conf.default.arp_filter" = true;

    "net.ipv6.conf.enp4s0.proxy_ndp" = true;
    "net.ipv6.conf.enp5s0.proxy_ndp" = true;
  };

  systemd.network = {
    enable = true;

    links."10-wan6" = {
      matchConfig.Path = "pci-0000:04:00.0";
      linkConfig = {
        MACAddress = "7A:B9:45:91:58:8E";

        # taken from systemd default 99-default.link
        NamePolicy = "keep kernel database onboard slot path";
        AlternativeNamesPolicy = "database onboard slot path";
      };
    };

    netdevs."100-br-lan" = {
      netdevConfig = {
        Name = constants.lanIface;
        Kind = "bridge";
      };
    };

    netdevs."100-wan4-dslite" = {
      netdevConfig = {
        Name = constants.transixIface;
        Kind = "ip6tnl";
      };
      tunnelConfig = {
        Mode = "ipip6";
        Local = constants.transixIpv6Host;
        Remote = constants.transixEndpoint;
        EncapsulationLimit = "none"; # otherwise the MTU drops by 8 bytes (1460 to 1452)
        DiscoverPathMTU = true;
      };
    };

    networks = lib.mkMerge [
      {
        "200-wan6" = {
          matchConfig.Name = constants.wanIface;
          networkConfig = {
            IPv6Forwarding = true;
            IPv6ProxyNDP = true;

            IPv6AcceptRA = true;
            IPv6LinkLocalAddressGenerationMode = "stable-privacy";
            IPv6PrivacyExtensions = true;
            Tunnel = constants.transixIface;
          };
          address = [
            constants.transixIpv6HostPrefix # static address for dslite
          ];
          ipv6AcceptRAConfig = {
            UseOnLinkPrefix = false;
            Token = "prefixstable";
          };
        };
      }
      {
        "210-wan4-dslite" = {
          matchConfig.Name = constants.transixIface;
          linkConfig.MTUBytes = constants.transixMTU;
          networkConfig = {
            IPv4Forwarding = true;
            LinkLocalAddressing = false;
          };
          address = [ "192.0.0.2/32" ];
          routes = [
            {
              Destination = "0.0.0.0/0";
            }
          ];
        };
      }
      {
        # see network/pppoe.nix for more
        "220-wan4-pppoe" = {
          matchConfig.Name = constants.pppoeIface;
          linkConfig.MTUBytes = constants.pppoeMTU;
          linkConfig.RequiredForOnline = false;
          networkConfig = {
            IPv4Forwarding = false; # turn this on if want to use as a gateway for lan

            KeepConfiguration = true; # otherwise it clears ip that pppd set
            LinkLocalAddressing = "no";
            IPv6AcceptRA = false;
          };
          linkConfig = {
            Multicast = false; # it is basically an ipv4-only point to point link here, do not do this if it has ipv6
          };
          # default routes are configured in ppp hooks due to race
          routingPolicyRules = [
            {
              FirewallMark = constants.pppoeFirewallMark;
              Table = constants.pppoeRouteTable;
            }
          ];
        };
      }
      {
        "300-br-lan" = {
          matchConfig.Name = constants.lanIface;
          networkConfig = {
            IPv6Forwarding = true;
            IPv4Forwarding = true;
            IPv6ProxyNDP = true;

            IPv6SendRA = true;
            IPv6AcceptRA = false;
            DHCPServer = true;

            ConfigureWithoutCarrier = true;
          };
          address = [
            constants.lanIpv6HostPrefix
            constants.lanIpv6UlaHostPrefix
            constants.lanIpv4HostPrefix
          ];
          dhcpServerConfig = {
            EmitRouter = true;
            EmitDNS = true;
            PoolOffset = 0;
            PoolSize = 200;
            DNS = [ constants.lanIpv4Host ];
            SendOption = [ "108:uint32:86400" ];
          };
          ipv6SendRAConfig = {
            DNS = [
              constants.lanIpv6Host
              constants.lanIpv6UlaHost
            ];
          };
          # for when nat64 is down so these don't go out upstream
          routes = [
            {
              Destination = constants.nat64Ipv6Prefix;
              Type = "unreachable";
              Metric = 4096;
            }
            {
              Destination = constants.nat64Ipv4EamtPrefix;
              Type = "unreachable";
              Metric = 4096;
            }
          ];
          ipv6Prefixes = [
            {
              Prefix = constants.wanIpv6Prefix;
              OnLink = false; # proxied NDP
              AddressAutoconfiguration = true;
            }
            {
              Prefix = constants.lanIpv6UlaPrefix;
              OnLink = true;
              AddressAutoconfiguration = true;
            }
          ];
          ipv6PREF64Prefixes = [
            {
              Prefix = constants.nat64Ipv6Prefix;
              LifetimeSec = 65528;
            }
          ];
        };
      }
      # configure lan bridge slave interfaces
      (builtins.listToAttrs (
        map (
          item:
          lib.nameValuePair item.configName {
            matchConfig.Name = item.ifaceName;
            networkConfig = {
              Bridge = constants.lanIface;
              ConfigureWithoutCarrier = true;
            };
            linkConfig = {
              RequiredForOnline = "no";
            };
          }
        ) constants.lanIfaceSlaves
      ))
      {
        "400-wg0" = {
          matchConfig.Name = constants.wg0Iface;
          linkConfig.MTUBytes = constants.wg0MTU;
          address = [
            constants.wg0Ipv6UlaHostPrefix
            constants.wg0Ipv4HostPrefix
          ];
        };
      }
      {
        "401-wg1" = {
          matchConfig.Name = constants.wg1Iface;
          linkConfig.MTUBytes = constants.wg1MTU;
          address = [
            constants.wg1Ipv6HostPrefix
            constants.wg1Ipv6UlaHostPrefix
            constants.wg1Ipv4HostPrefix
          ];
        };
      }
      {
        "500-nat64-host" = {
          matchConfig.Name = constants.nat64Iface;
          linkConfig = {
            RequiredForOnline = "no";
            MTUBytes = 65535;
          };
          networkConfig = {
            IPv6Forwarding = true;
            IPv4Forwarding = true;
            IPv6AcceptRA = false;
            # l3 netkit has no mac
            LinkLocalAddressing = "no";
            # install the routes even while the peer is down so rpf doesn't get irritated
            ConfigureWithoutCarrier = true;
          };
          routes = [
            { Destination = constants.nat64Ipv6Prefix; }
            { Destination = constants.nat64Ipv4EamtPrefix; }
          ];
        };
      }
    ];
  };
}
