{
  pkgs,
  lib,
  ...
}: {
  imports = [
    ../modules/hardware/gigabyte-xv23-zx0.nix
    ../modules/nfs/client.nix
    ../modules/amd_sev_snp.nix
    ../modules/nvidia
    ../modules/nix-farm/worker.nix
    ../modules/tribuchet
    ../modules/vllm.nix
  ];

  disko.rootDisk = "/dev/disk/by-id/nvme-SAMSUNG_MZQL23T8HCLS-00A07_S64HNS0WA06423";

  dse.vllm = {
    gpuMemoryUtilization = "0.90";
    maxNumSeqs = 64;
    hostKvCacheGiB = null;
  };

  networking.hostName = "polly";

  system.stateVersion = "25.11";
}