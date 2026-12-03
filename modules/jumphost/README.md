# SSH jump host

We have a VM from RBG (dosvm3.cit.tum.de) that is reachable via SSH from the
internet. It's ubuntu based as provided by RBG.

It runs two sshds that share the same host keys:

- `:22`, Ubuntu's sshd: all modification that has been done to it are in
  `apply.sh`. Astrid is configured to upload ssh keys to the `tunnel` user.
  RBG's LDAP accounts log in here.
- `:2222`, NixOS `login` container ([hosts/login.nix](../../hosts/login.nix)):
  follows our nixpkgs pin, so it supports key types that Ubuntu's OpenSSH
  does not know yet (e.g. `ssh-mldsa44-ed25519`). The keys of the `tunnel`
  user are part of the NixOS configuration and the container upgrades itself
  daily from CI like any other host.

## NixOS container

First install (does not touch the Ubuntu sshd):

```console
$ nix build .#nixosConfigurations.login.config.system.build.tarball
$ ./apply-container.sh -u <ldap-user> -e tarball=$(realpath result/tarball/nixos-system-x86_64-linux.tar.xz)
```

Later manual deployments: `inv deploy-login`.

```console
$ ssh -J tunnel@login.dos.cit.tum.de:2222 <user>@<host>.dos.cit.tum.de
```
