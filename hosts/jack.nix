{
  imports = [
    ../modules/hardware/supermicro-120U-TNR.nix
    ../modules/nfs/client.nix
    ../modules/nvidia
    ../modules/vfio/iommu-intel.nix
    ../modules/dpdk.nix
    ../modules/vllm.nix
    ../modules/k9
    ../modules/litellm
    ../modules/litellm/k9-key.nix
    ../modules/litellm/secrets.nix
    ../modules/llm-keys
  ];


  networking.hostName = "jack";

  # The A40 is used for senad's benchmarks: keep vLLM masked and avoid upgrades
  # and reboots, as a docker restart would kill the benchmark container.
  systemd.services.docker-vllm.enable = false;
  dse.autoUpgrade.pauseUntil = "2027-01-07";
  dse.autoReboot.pauseUntil = "2027-01-07";

  simd.arch = "icelake-server";

  system.stateVersion = "21.11";

  # no longer present
  #fileSystems."/ssd_extension" = {
  #  device = "ssd_extension/scratch";
  #  fsType = "zfs";
  #};

  #boot.zfs.extraPools = [ "ssd_extension" ];
}
