{
  self,
  lib,
  ...
}:
let
  # The jumphost has no user accounts of its own; everybody who may log in
  # anywhere in the cluster may jump through it. astrid imports all users.
  cluster = self.nixosConfigurations.astrid.config;
  sshKeys = lib.unique (
    lib.concatLists (lib.mapAttrsToList (_: user: user.openssh.authorizedKeys.keys) cluster.users.users)
  );
in
{
  users.users.tunnel = {
    isSystemUser = true;
    group = "tunnel";
    openssh.authorizedKeys.keys =
      (import ../lawful-access/util.nix {
        inherit lib;
        config = cluster;
      }).filter
        sshKeys;
  };
  users.groups.tunnel = { };

  services.openssh = {
    # The Ubuntu host bind-mounts its own host keys into the container, so
    # both sshds are the same host to clients and the existing certificates
    # (../sshd picks up the ITO-signed login-cert.pub) stay valid.
    hostKeys = [
      {
        path = "/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
      {
        path = "/etc/ssh/ssh_host_ecdsa_key";
        type = "ecdsa";
      }
      {
        path = "/etc/ssh/ssh_host_rsa_key";
        type = "rsa";
      }
    ];

    extraConfig = lib.mkAfter ''
      HostCertificate ${../sshd/certs/login-ecdsa-cert.pub}
      HostCertificate ${../sshd/certs/login-rsa-cert.pub}

      # Increase number of connections for deployment scripts
      MaxStartups 64:30:256

      Match User tunnel
        AllowTcpForwarding yes
        X11Forwarding no
        AllowAgentForwarding no
        PermitTunnel no
        PermitTTY no
    '';
  };
}
