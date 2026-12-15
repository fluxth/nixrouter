{
  config,
  lib,
  pkgs,
  sops-nix,
  ...
}:

let
  sopsNetworkdOwner = {
    owner = "root";
    group = "systemd-network";
    mode = "0440";
  };
in
{
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  imports = [
    ./serial.nix
    ./network/interfaces.nix
    ./network/firewall.nix
    ./network/pppoe.nix
    ./network/wireguard.nix
    ./services/openssh.nix
    ./services/dnsproxy.nix
    ./services/ndppd.nix
    ./services/ddns.nix
    ./services/bogons.nix
    ./services/nat64.nix
  ];

  sops = {
    defaultSopsFile = ./secrets/secrets.yml;
    defaultSopsFormat = "yaml";

    age.keyFile = "/var/lib/sops/age/key.txt";

    secrets."pppoe_credentials/bbexcite" = { };
    secrets."ddns/aws_credentials" = { };
    secrets."ddns/envfile" = { };
    secrets."wireguard/wg0/private_key" = sopsNetworkdOwner;
    secrets."wireguard/wg0/peer2/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg0/peer3/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg0/peer4/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg0/peer5/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg0/peer6/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg1/private_key" = sopsNetworkdOwner;
    secrets."wireguard/wg1/peer2/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg1/peer3/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg1/peer5/preshared_key" = sopsNetworkdOwner;
    secrets."wireguard/wg1/peer6/preshared_key" = sopsNetworkdOwner;
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.kernelParams = [ "console=ttyS4,115200" ]; # see serial.nix for more
  boot.kernelModules = [ "jool_siit" ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "nixrouter";

  time.timeZone = "Asia/Tokyo";
  i18n.defaultLocale = "en_US.UTF-8";

  security.sudo.wheelNeedsPassword = false;
  users.users.supervisor = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    packages = with pkgs; [
      git
      dig
      htop
      sops
    ];
    openssh.authorizedKeys.keys = [
      "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAl9OGHNTig01bVqn4zE3rQ8tPgaGu9ZX3K7UUBE2E4++BYIzByPe3RlVsyA8DS8zLyzAmMG32rmxhZTIR4IXExaXfCtFfFzEkQ+/orvIN4AY8P+yrCQPZTIxIpVOtrnyj+2a5Kts4ddKNLfVKWxPM6OA1Dt/u+72qNMSjt9UYBYykjRp40cKO5s7se5foC+w2XgkqHesKEstBo3XYuy54xvYLB8c/dEW14cpn0eQbinYMSezGv3bHjVcCuFlzLVTxdH4hk/pmPo0bc0RCGNp8HxuJx/v4pSqsbxQV5DsTQpKojH+/aheI9tZa9056AluZLkA1qYKsDXHTDp0mksQIHbiLx3jyFVJJrbiVV5F6gfz2CjRSttBe3/aNrK6P2C9uZ3MI4l1n/n3S+4KAodIM5oG9gtYSyPGLQrx81FQFQQ3aXMshvtDcRRnkWoridC98cRASbB1p6yMQkWtpI+flQoP+vlRGKj3cs8WT+8KQPBmJiq7CmyMCqt5Z+0L1W3WyMXNb9tzrAnDaa8/0CS1bC7ea7amCNLtg1ruJOTrGysbU1bXQOGvTug/8bL9H66vAfvvAOdFwBpKm4Kybb7XTLsFaQoCO5jZSlcAW6VgiscJvD+N3QaF4bPHRLmKFKq3+UYvSQ5vRHlj5EmmJKPKXBEicWBdTor96rD27MPe2mJjJ1cfKldX/DE3+XFff4uWqRmoXgb5OoFlffEWsdqj8J2widiKeltYASdxbR74Nd3ITWNMaDdTVhzeELvjqagdfQgX3IayaxTC1F8L4DQGrzHil2RNnC6uuQjxOCpwh11mUhKo9uPXS0XMnnAEJjTAPBlY1VnF+bJuSIhw9RiTGfv/j5huOR/hwd2ODGqE24YwHTkeReUkwm7yB78QeiG2BvuriHVI6f6/y7X9RROjt5wilMTh5H+dDhXvYH+ndhg2luZmIb0d9rKVE+ONyuVoaA2eaSD4pSRN/Egh3yIWpsoZZzBrYFNl7HCuMrAe0BuMLoU3TJNJFC0udTaUXNnz2jBw0UPrVzxcvUBXOxTK/g9XU3tCJ8Xu7LHLRx6oHsJmeV6zBsebYPSvmi2Dq22DqrLKcgwCrJCFW9D/xnsuoZgTtQmNlAV6H2Xb37NveM3g4yYEDRV1nKJa9Xq+hIfOz6eupf4PijcgKxg5+Eix7Jade/xrHefCUr1EarWIMul95JPzRLnwUD9jBGL/p1IdDLXSoq3RBFhYePt3ky3efyhGCBJLQRjJX4634RN9bWM6ulelcB70NuasBIo3YmHsx8nexMrW3L3suOK0zWSW0KuxIcCVNA7pHAsh0wdoFDAHiVNkmv1QBeJFND8rkfKBv7t7lbxLXucDHL/8nmg0JHGCQec7SdkqtwYfpIbs35W13VDdWPaxf+jaZOSvPUIypBlxv+jjdeciNcu+iLGtbaQT4ZfVlfTSwYrfGtBDbUj37XCQpGD27mbQKPct5QPZFMVB7vEFNgKEaoteInubxgO2GWBKGhNA0g+Hk19ZvmTU5+25/Te6vM4O0Wfik7L/+qLsQ2mjUzxqzNmDysaDu44HNgha/AInwq4QSgGfPxkdXMKsqXkBrAqojSSz859jAcvgywytE/299SCW4hnunHFysyhIE8n9N3jMHvjkiUD2PX2mdOv7sEGHkzLBn+KQnnopB228ruG+IxHr+hTOKpY5hw8Rb9f1ZR2mHO+sr8aB7mLj20jBXkLcziL3IX31GesG7hFt9pFoIVZvu7x0Ynfe/3ZX3iqDx8Ropn9SHibyHf/OBeudIZAnR4yF9rSlV"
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
      wireguard-tools
    ];
  };

  services.journald.settings.Journal = {
    MaxRetentionSec = "1week";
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
