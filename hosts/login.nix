# nspawn container on dosvm3.cit.tum.de (login.dos.cit.tum.de): ssh jumphost.
# The Ubuntu side is set up by modules/jumphost/apply-container.sh.
{
  imports = [
    ../modules/nspawn-container.nix
    ../modules/jumphost/sshd.nix
  ];

  networking.hostName = "login";

  # The Ubuntu host owns the uplink in the shared network namespace. This has
  # to sort before 10-ethernet from ../modules/network.nix, otherwise the
  # container runs a second DHCP client on the host's interface and takes the
  # host's addresses down with it when it stops.
  systemd.network.networks."05-host-ethernet" = {
    matchConfig.Type = "ether";
    linkConfig.Unmanaged = true;
  };
  systemd.network.wait-online.enable = false;

  system.stateVersion = "26.05";
}
