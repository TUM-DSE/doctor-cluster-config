{ pkgs, ... }:
{
  imports = [
    ../modules/hardware/poweredge7625.nix
    ../modules/nfs/client.nix
    # SVSM host kernel for the CoCo/veritas experiments. CUDA on the host works
    # with it as long as the H100 is not in Confidential Compute mode.
    # Do not deploy from an old checkout.
    ../modules/amd_sev_svsm.nix
    ../modules/nvidia
    ../modules/vllm.nix
    ../modules/vfio/iommu-amd.nix

    ../modules/kata-container
    ../modules/tribuchet
  ];

  # Started on demand with `systemctl start docker-vllm`, so that the H100 stays
  # available for passthrough to confidential VMs.
  dse.vllm = {
    autoStart = false;
    gpuMemoryUtilization = "0.90";
    maxNumSeqs = 64;
    hostKvCacheGiB = null;
    # Linux 6.11 cannot pin more than 2GB at once, fixed in 6.12 by
    # 94efde1d1539 ("mm/gup: avoid an unnecessary allocation call for
    # FOLL_LONGTERM cases").
    ngramTableInVram = true;
  };

  simd.arch = "znver4";

  disko.rootDisk = "/dev/disk/by-id/nvme-SAMSUNG_MZQL23T8HCLS-00A07_S64HNJ0X815786";

  services.ollama = {
    enable = true;
    package = pkgs.ollama-cuda;
  };

  networking.hostName = "jamie";

  system.stateVersion = "23.05";

  # No kernel reboots during the veritas experiments (Teofil, 6f783a9e).
  dse.autoReboot.pauseUntil = "2026-09-12";
}
