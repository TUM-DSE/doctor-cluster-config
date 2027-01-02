{ pkgs, lib, ... }:
{
  virtualisation.docker.enable = lib.mkForce false;
  virtualisation.podman = {
    enable = true;
    extraPackages = [ pkgs.zfs ];
    dockerCompat = true;
    dockerSocket.enable = true;
  };

  virtualisation.containers.storage.settings = {
    storage.driver = "zfs";
    storage.options.zfs.fsname = "zroot/docker";
  };
  virtualisation.containers.storage.rootful.settings.storage = {
    graphroot = "/var/lib/containers/storage";
    runroot = "/run/containers/storage";
  };
}
