#!/usr/bin/env bash
set -euo pipefail

if [ -n "${PAUSE_UNTIL:-}" ] && [[ "$(date +%F)" < "$PAUSE_UNTIL" ]]; then
  echo "paused until $PAUSE_UNTIL by the host configuration, skipping"
  exit 0
fi

hostname=$(uname -n)
# nixbot publishes under checks.<buildPlatform.system>, not the runtime arch.
p=$(curl -fsSL "https://buildbot.dse.in.tum.de/nix-outputs/github/TUM-DSE/doctor-cluster-config/master/checks.${NIX_SYSTEM}.nixos-$hostname")

if [[ "$(readlink /run/current-system)" == "$p" ]]; then
  echo "Already at $p, nothing to do"
  exit 0
fi

echo "Updating to $p"
nix-store --option narinfo-cache-negative-ttl 0 --realise "$p"
nix-env --profile /nix/var/nix/profiles/system --set "$p"

/nix/var/nix/profiles/system/bin/switch-to-configuration switch

# A switch that bumps the nvidia driver re-points /run/opengl-driver while
# the old kernel module stays loaded; the GPU stays broken until reboot.
nvidia_driver_mismatch() {
  if [ ! -r /sys/module/nvidia/version ] || [ ! -e /run/opengl-driver/lib/libcuda.so.1 ]; then
    return 0
  fi
  local loaded userspace
  loaded=$(cat /sys/module/nvidia/version)
  userspace=$(basename "$(readlink -f /run/opengl-driver/lib/libcuda.so.1)")
  userspace=${userspace#libcuda.so.}
  [ "$loaded" = "$userspace" ] && return 0
  echo "nvidia driver mismatch: loaded module $loaded, activated userspace $userspace"
  return 1
}

if ! nvidia_driver_mismatch; then
  # reboot in 24 hours; || true keeps a scheduling failure from skipping the wall
  msg="$(shutdown -r +1440 2>&1 || true)"
  {
    echo "nvidia driver updated without a reboot; the GPU stays broken until one happens"
    echo "$msg"
  } | wall
fi
