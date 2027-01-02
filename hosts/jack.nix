{
  imports = [
    ../modules/hardware/supermicro-120U-TNR.nix
    ../modules/nfs/client.nix
    ../modules/nvidia
    ../modules/vfio/iommu-intel.nix
    ../modules/dpdk.nix
    ../modules/vllm.nix
    ../modules/k9
    ../modules/k9/backup.nix
    ../modules/litellm
    ../modules/litellm/k9-key.nix
    ../modules/litellm/secrets.nix
    ../modules/llm-keys
  ];


  networking.hostName = "jack";

  simd.arch = "icelake-server";

  system.stateVersion = "21.11";

  # no longer present
  #fileSystems."/ssd_extension" = {
  #  device = "ssd_extension/scratch";
  #  fsType = "zfs";
  #};

  #boot.zfs.extraPools = [ "ssd_extension" ];
}
