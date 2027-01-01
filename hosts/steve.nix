{ config, lib, pkgs, ... }:
{
  imports = [
    ../modules/hardware/supermicro-322GA-NR.nix
    ../modules/nfs/client.nix
    ../modules/nfs
    ../modules/nvidia
    ../modules/vfio/iommu-intel.nix
    ../modules/ccache.nix
    ../modules/nix-farm/worker.nix
    ../modules/tribuchet
    ../modules/vllm.nix
  ];

  disko.rootDisk = "/dev/disk/by-id/nvme-SAMSUNG_MZQL23T8HCLS-00A07_S64HNN0XA09313";

  services.ollama = {
    enable = true;
    package = pkgs.ollama-cuda;
  };

  # The H200 is shared with experiments and vLLM reserves most of its memory:
  # start on demand with `systemctl start docker-vllm`.
  dse.vllm = {
    autoStart = false;
    gpuMemoryUtilization = "0.90";
    maxNumSeqs = 64;
    hostKvCacheGiB = null;
  };

  # 615 for the H200, newer than the production branch in nixos-26.05.
  # Drop this with nixos-26.11, where production is 620.
  hardware.nvidia.package = lib.mkForce (
    config.boot.kernelPackages.nvidiaPackages.mkDriver {
      version = "615.78.08";
      sha256_64bit = "sha256-Pj9t3cLudnoIGFMAr3vjyyhuznZpjS3eNSRZl4LQf/4=";
      sha256_aarch64 = "sha256-UHYBE1AYHoGgMfD9AS/jX+S+N8eCDWUft6qolK9Eejc=";
      openSha256 = "sha256-HBINiOjL0ZJLIAJeNIBYHBnwgUXtNwPPtnFpAI1YwF4=";
      settingsSha256 = "sha256-inDRpG02sdDgHmlqgu/DsgK8OFdOt1fZIYyXdhlGC/c=";
      persistencedSha256 = "sha256-RzeR6Ldct6MUxjnXRyThdh5Y3jjMehTVg85MtwuWNX4=";
    }
  );

  networking.hostName = "steve";
  virtualisation.libvirtd.enable = true;
  # to do passthrough without having to sudo
  security.pam.loginLimits = [
	{ domain = "@kvm"; type = "soft"; item = "memlock"; value = "unlimited"; }
  	{ domain = "@kvm"; type = "hard"; item = "memlock"; value = "unlimited"; }
  ];
  boot.kernelModules = [ "kvm-intel" ];

  system.stateVersion = "22.11";
}
