{
  config,
  lib,
  pkgs,
  ...
}:

{
  services.openssh = {
    enable = true;

    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_mldsa44_ed25519_key";
        type = "mldsa44-ed25519";
      }
    ];

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      X11Forwarding = false;

      Macs = null;
      Ciphers = [
        "chacha20-poly1305@openssh.com"
        "aes256-gcm@openssh.com"
      ];
      KexAlgorithms = [ "mlkem768x25519-sha256" ];
      HostKeyAlgorithms = "ssh-mldsa44-ed25519";
      # TODO: limit to only ssh-mldsa44-ed25519 key when support more widespread
      PubkeyAcceptedAlgorithms = "ssh-mldsa44-ed25519,ecdsa-sha2-nistp521";

      ClientAliveInterval = 60;
      ClientAliveCountMax = 2;
    };
  };
}
