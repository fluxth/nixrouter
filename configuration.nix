# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{ config, lib, pkgs, sops-nix, ... }:

{
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  sops = {
    defaultSopsFile = ./secrets/secrets.yml;
    defaultSopsFormat = "yaml";

    age.keyFile = "/var/lib/sops/age/key.txt";

    secrets."pppoe_credentials/bbexcite" = { };
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;

  boot.kernelParams = [
    "console=ttyS4,115200"
  ];

  # Disable the upstream getty module's automatic configuration for serial-getty@
  # This prevents conflicts with our custom configuration
  systemd.services."serial-getty@" = {
    enable = false;
  };

  # Configure our own serial-getty@ttyS4 service
  systemd.services."serial-getty@ttyS4" = {
    enable = true;
    wantedBy = [ "getty.target" ];
    after = [ "systemd-user-sessions.service" ];
    wants = [ "systemd-user-sessions.service" ];
    serviceConfig = {
      Type = "idle";
      Restart = "always";
      Environment = "TERM=vt220";
      ExecStart = "${pkgs.util-linux}/bin/agetty --login-program ${pkgs.shadow}/bin/login --noclear --keep-baud ttyS4 115200,57600,38400,9600 vt220";
      UtmpIdentifier = "ttyS4";
      StandardInput = "tty";
      StandardOutput = "tty";
      TTYPath = "/dev/ttyS4";
      TTYReset = "yes";
      TTYVHangup = "yes";
      IgnoreSIGPIPE = "no";
      SendSIGHUP = "yes";
    };
  };

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  boot.kernel.sysctl = {
    "net.ipv4.conf.all.forwarding" = true;
    "net.ipv6.conf.all.forwarding" = true;

    "net.ipv4.conf.all.arp_filter" = 1;
    "net.ipv4.conf.default.arp_filter" = 1;

    "net.ipv6.conf.enp4s0.proxy_ndp" = 1;
    "net.ipv6.conf.enp5s0.proxy_ndp" = 1;

    # TODO: reverse path filtering
  };

  networking = {
    hostName = "nixrouter";

    useDHCP = false;
    useNetworkd = true;

    nameservers = [ "::1" ];
  };

  # use dnsproxy instead
  services.resolved.enable = false;

  services.dnsproxy = {
    enable = true;

    settings = {
      upstream = [
        "quic://[2620:fe::fe]/dns-query"
        "quic://[2620:fe::9]/dns-query"
      ];

      dnssec = true;
    };
  };

  services.pppd = {
    enable = true;
    peers = {
      bbexcite = {
        autostart = true;
        enable = true;
        config = ''
          plugin pppoe.so
          enp4s0

          file ${config.sops.secrets."pppoe_credentials/bbexcite".path}

          persist
          noipdefault
          nodefaultroute
          noauth
          hide-password
          maxfail 0
          holdoff 10
          mtu 1454

          ifname wan4-pppoe
        '';
      };
    };
  };

  environment.etc.ppp-up = {
    enable = true;
    target = "ppp/ip-up";
    mode = "0755";
    text = ''
      #!${pkgs.bash}/bin/bash
      ${pkgs.logger}/bin/logger "$1 is up"
      if [ $IFNAME = "wan4-pppoe" ]; then
        ${pkgs.logger}/bin/logger "bbexcite pppoe online, adding default route"

        ${pkgs.iproute2}/bin/ip route add default dev wan4-pppoe table 20
        ${pkgs.systemd}/bin/networkctl reconfigure wan4-pppoe
      fi
    '';
  };

  environment.etc.ppp-down = {
    enable = true;
    target = "ppp/ip-down";
    mode = "0755";
    text = ''
      #!${pkgs.bash}/bin/bash
      ${pkgs.logger}/bin/logger "$1 is down"
      if [ $IFNAME = "wan4-pppoe" ]; then
        ${pkgs.logger}/bin/logger "bbexcite pppoe offline, removing default route"

        ${pkgs.iproute2}/bin/ip route del default dev wan4-pppoe table 20
      fi
    '';
  };

  systemd.network = {
    enable = true;

    netdevs."15-dslite" = {
      netdevConfig = {
        Name = "wan4-dslite";
        Kind = "ip6tnl";
      };
      tunnelConfig = {
        Mode = "ipip6";
        Local = "slaac";
        Remote = "2404:8e00::feed:101";
        EncapsulationLimit = "none"; # otherwise the MTU drops to 1452
        DiscoverPathMTU = true;
      };
    };

    networks."10-backup" = {
      matchConfig.Name = "enp8s0"; # 2.5GbE port 5
      networkConfig = {
        DHCPServer = true;
      };
      dhcpServerConfig = {
        EmitRouter = false; # not router
        EmitDNS = false;
        PoolOffset = 100;
        PoolSize = 100;
      };
      address = [
        "192.168.1.1/24"
      ];
    };

    networks."20-wan6" = {
      matchConfig.Name = "enp4s0"; # 2.5GbE port 1
      networkConfig = {
        IPv6AcceptRA = "yes";
        IPv6Forwarding = true;
        IPv6LinkLocalAddressGenerationMode = "stable-privacy";
        IPv6PrivacyExtensions = true;
        Tunnel = "wan4-dslite";
      };
      ipv6AcceptRAConfig = {
        UseOnLinkPrefix = false;
        Token = "prefixstable";
      };
    };

    networks."25-wan4-dslite" = {
      matchConfig.Name = "wan4-dslite";
      linkConfig.MTUBytes = "1460";
      networkConfig = {
        IPv4Forwarding = true;
      };
      address = [ "192.0.0.2" ];
      routes = [
        {
          Destination = "0.0.0.0/0";
        }
      ];
    };

    networks."26-wan4-pppoe" = {
      matchConfig.Name = "wan4-pppoe";
      linkConfig.MTUBytes = "1454";
      linkConfig.RequiredForOnline = false;
      networkConfig = {
        IPv4Forwarding = false; # turn this on if want to use as a gateway for lan
        KeepConfiguration = true; # otherwise it clears ip that pppd set
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
      # default routes are configured in ppp hooks due to race
      routingPolicyRules = [
        {
          FirewallMark = "20";
          Table = "20";
        }
      ];
    };

    networks."30-lan" = {
      matchConfig.Name = "enp5s0"; # 2.5GbE port 2
      networkConfig = {
        IPv6SendRA = true;
        IPv6AcceptRA = false;
        DHCPServer = true;
        IPv4Forwarding = true;
        IPv6Forwarding = true;
      };
      address = [
        "2409:10:720:c200::1/64"
        "10.0.0.1/24"
      ];
      dhcpServerConfig = {
        EmitRouter = true;
        EmitDNS = true;
        PoolOffset = 100;
        PoolSize = 100;
        DNS = [
          "10.0.0.1"
        ];
      };
      ipv6SendRAConfig = {
        DNS = [ "2409:10:720:c200::1" ];
      };
      ipv6Prefixes = [
        {
          Prefix = "2409:10:720:c200::/64";
          OnLink = true;
          AddressAutoconfiguration = true;
        }
      ];
    };

    networks."90-labwan" = {
      matchConfig.Name = "enp7s0"; # 2.5GbE port 4
      networkConfig = {
        IPv6AcceptRA = "yes";
        DHCP = "yes";
      };
    };
  };

  services.ndppd = {
    enable = true;

    proxies."enp4s0" = {
      router = false;

      rules."2409:10:720:c200::/64" = {
        method = "iface";
        interface = "enp5s0";
      };
    };
  };

  time.timeZone = "Asia/Tokyo";
  i18n.defaultLocale = "en_US.UTF-8";

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.supervisor = {
    isNormalUser = true;
    extraGroups = [ "wheel" ]; # Enable ‘sudo’ for the user.
    packages = with pkgs; [
      git
      dig
      htop
      sops
    ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILzo/1Jt86KbVV2gVFG27JqyxglPejOZrN/B6Eo/YDi5" # content of authorized_keys file
    ];
  };

  environment = {
    variables = {
      EDITOR = "vim";
      SOPS_AGE_KEY_FILE = config.sops.age.keyFile;
    };
    sessionVariables = {
      SOPS_AGE_KEY_FILE = config.sops.age.keyFile;
    };
    systemPackages = with pkgs; [
      vim
      tcpdump
      conntrack-tools
    ];
  };

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;

    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      X11Forwarding = false;

      Macs = null;
      KexAlgorithms = [ "mlkem768x25519-sha256" ];
      Ciphers = [
        "chacha20-poly1305@openssh.com"
        "aes256-gcm@openssh.com"
      ];
    };

    # unfortunately these don't exist in nix mapping yet
    extraConfig = ''
      HostKeyAlgorithms ssh-ed25519
      PubkeyAcceptedKeyTypes ssh-ed25519
    '';
  };

  networking.firewall.enable = false;
  networking.nftables = {
    enable = true;
    tables.firewall = {
      family = "inet";
      content = ''
        chain input {
          type filter hook input priority 0; policy drop;

          # stateless rules
          iifname "lo" accept
          iifname "enp4s0" ip6 saddr { 2404:8e00::feed:100, 2404:8e00::feed:101, 2404:8e00::feed:102 } ip6 nexthdr ipv4 accept

          # conntrack
          ct state { established, related } accept
          ct state invalid counter drop

          # stateful rules
          meta l4proto { icmp, ipv6-icmp } counter accept
          tcp dport 22 accept
          iifname "enp5s0" udp dport 67 accept
          iifname "enp5s0" udp dport 53 accept

          counter
        }

        chain forward {
          type filter hook forward priority 0; policy drop;

          # conntrack
          ct state { established, related } accept
          ct state invalid counter drop

          # ds-lite MSS clamping
          oifname "wan4-dslite" meta nfproto ipv4 tcp flags syn tcp option maxseg size set rt mtu counter

          # stateful rules
          iifname "enp5s0" ip6 saddr { 2409:10:720:c200::/64 } counter accept
          iifname "enp5s0" ip saddr { 10.0.0.0/24 } counter accept

          counter
        }

        chain output {
          type filter hook output priority 0; policy accept;

          # stateless rules
          oifname "lo" accept
          oifname "enp4s0" ip6 daddr { 2404:8e00::feed:100, 2404:8e00::feed:101, 2404:8e00::feed:102 } ip6 nexthdr ipv4 accept

          # conntrack
          ct state { established, related } accept
          ct state invalid counter drop

          # stateful rules
          meta l4proto { icmp, ipv6-icmp } counter accept
          tcp sport 32768-60999 tcp flags syn / fin,syn,rst,ack counter accept
          udp sport 32768-60999 counter accept
          ip6 nexthdr udp udp sport 546 udp dport 547 counter accept comment "allow dhcpv6"

          counter log prefix "output-drop: "
        }
      '';
    };

    tables.raw = {
      family = "inet";
      content = ''
        chain prerouting {
          type filter hook prerouting priority raw; policy accept;

          iifname "lo" notrack
          iifname "enp4s0" ip6 saddr { 2404:8e00::feed:100, 2404:8e00::feed:101, 2404:8e00::feed:102 } ip6 nexthdr ipv4 notrack
        }

        chain output {
          type filter hook output priority raw; policy accept;

          oifname "lo" notrack
          oifname "enp4s0" ip6 daddr { 2404:8e00::feed:100, 2404:8e00::feed:101, 2404:8e00::feed:102 } ip6 nexthdr ipv4 notrack
        }
      '';
    };

    tables.mangle = {
      family = "inet";
      content = ''
        chain prerouting {
          type filter hook prerouting priority mangle; policy accept;

          iifname "wan4-pppoe" ct state new ct mark set 20 counter
        }

        chain output {
          type route hook output priority mangle; policy accept;

          ct mark 20 meta mark set ct mark counter
        }
      '';
    };
  };

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}

