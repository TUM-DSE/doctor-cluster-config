#!/usr/bin/env bash
set -euo pipefail

if [ -n "${PAUSE_UNTIL:-}" ] && [[ "$(date +%F)" < "$PAUSE_UNTIL" ]]; then
  echo "paused until $PAUSE_UNTIL by the host configuration, skipping"
  exit 0
fi

booted="$(readlink /run/booted-system/{initrd,kernel,kernel-modules})"
built="$(readlink /nix/var/nix/profiles/system/{initrd,kernel,kernel-modules})"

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

reason=""
if [ "$booted" != "$built" ]; then
  reason="kernel update"
elif ! nvidia_driver_mismatch; then
  reason="nvidia driver mismatch"
fi
if [ -z "$reason" ]; then
  echo "No kernel or nvidia driver update... skipping reboot"
else
  echo "Rebooting for: $reason"
  # reboot in 24 hours; || true keeps a scheduling failure from skipping the wall
  msg="$(shutdown -r +1440 2>&1 || true)"
  echo "$msg" | wall
fi
