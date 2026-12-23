{
  config,
  lib,
  pkgs,
  ...
}:

{
  # use dnsproxy instead
  services.resolved.enable = false;
  networking.nameservers = [ "::1" ];

  services.dnsproxy = {
    enable = true;

    settings = {
      upstream = [
        "quic://[2620:fe::fe]/dns-query"
        "quic://[2620:fe::9]/dns-query"
      ];

      dnssec = true;

      cache = true;
      cache-size = 256000; # 250 KiB
      cache-min-ttl = 60;
      cache-max-ttl = 43200;

      dns64 = true;
      # dns64-prefix = "64:ff9b::";
    };
  };
}
