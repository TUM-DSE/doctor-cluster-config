{ nixpkgs, nixosSystem, sops-nix, inputs, pkgs
, installer ? "cd-dvd/installation-cd-minimal.nix"
, extraModules ? [ ]
}:
nixosSystem {
  modules = [{
    nixpkgs.pkgs = pkgs;
    imports = [
      "${nixpkgs}/nixos/modules/installer/${installer}"
      ./base-config.nix
      ./nix-settings.nix
      sops-nix.nixosModules.default
      { _module.args.inputs = inputs; }
    ] ++ extraModules;
  }];
}
