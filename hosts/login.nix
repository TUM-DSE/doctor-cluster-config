# nspawn container on dosvm3.cit.tum.de (login.dos.cit.tum.de): ssh jumphost.
# The Ubuntu side is set up by modules/jumphost/apply-container.sh.
{
  imports = [
    ../modules/nspawn-container.nix
    ../modules/jumphost/sshd.nix
  ];

  networking.hostName = "login";

  system.stateVersion = "26.05";
}
