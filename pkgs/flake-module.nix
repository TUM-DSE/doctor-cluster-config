{ inputs, self, ... }:
{
  # packages for x86 only
  flake.packages.x86_64-linux =
    let
      pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
    in
    {
      sfc-drivers = pkgs.callPackage ./xilinx/sfc-driver.nix {
        inherit (pkgs.linuxPackages) kernel;
      };

      xrt = pkgs.callPackage ./xilinx/xrt.nix { };
      xrt-drivers = pkgs.callPackage ./xilinx/xrt-drivers.nix {
        inherit (self.packages.x86_64-linux) xrt;
        inherit (pkgs.linuxPackages_6_8) kernel;
      };
      coyote-driver = pkgs.callPackage ./xilinx/coyote-driver.nix {
        src = inputs.coyote;
        inherit (pkgs.linuxPackages) kernel;
      };
      xntools-core = pkgs.callPackage ./xilinx/xntools-core.nix { };

      firmware-sn1000 = pkgs.callPackage ./xilinx/firmware-sn1000.nix { };

      xilinx-env = pkgs.callPackage ./xilinx/fhs-env.nix { };
      xilinx-firmware = pkgs.callPackage ./xilinx/firmware.nix { };
      xilinx-cable-drivers = pkgs.callPackage ./xilinx/cable-drivers { };
      intel-cable-drivers = pkgs.callPackage ./intel-fpgas/cable-drivers { };
      intel-opencl-drivers = pkgs.callPackage ./intel-fpgas/opencl-drivers { };
    };

  flake.packages.aarch64-linux =
    let
      pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    in
    {
      clang-morello-unwrapped = pkgs.callPackage ./clang-morello { };
      clang-morello = pkgs.wrapCC self.packages.aarch64-linux.clang-morello-unwrapped;
      bintools-morello = pkgs.wrapBintoolsWith { bintools = self.packages.aarch64-linux.clang-morello-unwrapped; };
      linux-morello = pkgs.callPackage ./kernels/linux-morello.nix {
        inherit (self.packages.aarch64-linux) clang-morello bintools-morello clang-morello-unwrapped;
      };
      linux-morello-headers = pkgs.callPackage ./kernels/linux-morello-headers.nix {
        inherit (self.packages.aarch64-linux) linux-morello;
      };
      musl-morello-purecap = pkgs.callPackage ./musl-morello-purecap { inherit (self.packages.aarch64-linux) clang-morello; };
      llvm-morello-purecap = pkgs.callPackage ./llvm-morello-purecap { inherit (self.packages.aarch64-linux) clang-morello musl-morello-purecap linux-morello-headers; };
    };

  # packages for many targets:
  perSystem =
    {
      pkgs,
      inputs',
      self',
      system,
      lib,
      ...
    }:
    {
      packages = {
        nix-farm = pkgs.callPackage ./nix-farm/package.nix {
          nix-fast-build = inputs'.nix-fast-build.packages.default;
          pluginDispatcher = inputs'.nix-grpc-store.packages.plugin-dispatcher;
        };
      } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        netboot = pkgs.symlinkJoin {
          name = "netboot";
          paths = with self.nixosConfigurations."netboot-installer-${system}".config.system.build; [
            netbootRamdisk
            kernel
            netbootIpxeScript
          ];
        };
        install-iso = self.nixosConfigurations."install-iso-${system}".config.system.build.isoImage;
      };
    };
}
