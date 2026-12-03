#!/usr/bin/env bash
# Ubuntu side of the `login` NixOS container (the NixOS side is
# `inv deploy-login`). Does not touch the Ubuntu sshd. First install:
#   nix build .#nixosConfigurations.login.config.system.build.tarball
#   ./apply-container.sh -u <ldap-user> -e tarball=$(realpath result/tarball/nixos-system-x86_64-linux.tar.xz)
set -euo pipefail
cd "$(dirname "$0")"
ansible-playbook -i inventory nspawn.yml "$@"
