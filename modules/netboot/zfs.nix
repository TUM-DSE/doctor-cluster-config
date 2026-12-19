{ ... }:
{
  boot.supportedFilesystems = [ "zfs" ];
  networking.hostId = "ac174b52";
  # same as on the hosts, see configurations.nix
  boot.zfs.forceImportRoot = false;
}
