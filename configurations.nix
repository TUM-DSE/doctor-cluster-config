{ self, inputs, ... }:
let
  inherit
    (inputs)
    nixpkgs
    kartei
    sops-nix
    nixos-hardware
    srvos
    disko
    ;

  nixosSystem = args: nixpkgs.lib.nixosSystem ({
    specialArgs = { inherit self inputs; };
  } // args);

  # everything but the retiolum vpn: the public jumphost is not part of it
  baseModules = [
    # only include admins here for monitoring/backup infrastructure
    ./modules/users/admins.nix
    ./modules/users/extra-user-options.nix
    ./modules/packages.nix
    ./modules/nix-daemon.nix
    ./modules/auto-upgrade.nix
    ./modules/no-downgrade.nix
    ./modules/hosts.nix
    ./modules/network.nix
    ./modules/fluent-bit.nix
    ./modules/zsh.nix
    ./modules/systemd.nix
    ./modules/cleanup.nix
    ./modules/zfs-dedup.nix
    ./modules/sshd
    ./modules/register-flake.nix

    disko.nixosModules.disko

    srvos.nixosModules.server

    srvos.nixosModules.mixins-telegraf
    srvos.nixosModules.mixins-terminfo
    srvos.nixosModules.mixins-nix-experimental

    inputs.fast-nix-gc.nixosModules.default

    sops-nix.nixosModules.sops
    ({ pkgs
     , config
     , lib
     , ...
     }: let
       sopsFile = ./. + "/hosts/${config.networking.hostName}.yml";
    in {
      # TODO: share nixpkgs for each machine to speed up local evaluation.
      #nixpkgs.pkgs = self.inputs.nixpkgs.legacyPackages.${system};

      users.withSops = builtins.pathExists sopsFile;
      sops.secrets = lib.mkIf (config.users.withSops) {
        root-password-hash.neededForUsers = true;
      };
      sops.defaultSopsFile = lib.mkIf (builtins.pathExists sopsFile) sopsFile;

      time.timeZone = "UTC";

      # Our pools are imported via cache file / explicit pool lists, so we do
      # not need to force-import the root pool. Silences the 26.11 deprecation
      # warning and follows the upcoming default.
      boot.zfs.forceImportRoot = false;

      # Let mixins-latest-zfs-kernel pick linux_latest instead of the LTS
      # kernel. linux 6.18.45 breaks bnxt_en (page_pool_create_percpu()
      # fails with -EINVAL, NIC never comes up) which took eliza, mickey,
      # astrid and dan offline; 7.1.x is known good on amy/clara/ian.
      boot.zfs.package = pkgs.zfs_unstable;
    })
    kartei.nixosModules.ca
  ];

  commonModules = baseModules ++ [
    ./modules/tinc.nix
    kartei.nixosModules.retiolum
  ];

  computeNodeModules =
    commonModules ++ [
      srvos.nixosModules.mixins-latest-zfs-kernel
      ./modules/users
      ./modules/tracing.nix
      ./modules/scratch-space.nix
      ./modules/docker.nix
      ./modules/bootloader.nix
      ./modules/nix-ld.nix
      ./modules/envfs.nix
      ./modules/mosh.nix
      ./modules/qemu-bridge.nix
      ./modules/doctor-VMs.nix
      ./modules/nix-index.nix
      ./modules/no-nouveau.nix
    ];

  pkgsForSystem = system: import nixpkgs {
    inherit system;
    config.allowUnfree = true;
  };
  pkgs-x86_64-linux = pkgsForSystem "x86_64-linux";
  pkgs-aarch64-linux = pkgsForSystem "aarch64-linux";
in
{
  # Define machine modules
  flake.nixosModules = {
    doctor = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        commonModules
        ++ [
          srvos.nixosModules.roles-prometheus
          ./hosts/doctor.nix
        ];
    };

    nixcache = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        commonModules
        ++ [
          ./hosts/nixcache.nix
        ];
    };

    login = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        baseModules
        ++ [
          ./hosts/login.nix
        ];
    };

    rose = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/rose.nix
        ];
    };

    amy = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/amy.nix
        ];
    };
    
    clara = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/clara.nix
        ];
    };

    clockwork = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/clockwork.nix
        ];
    };

    yasmin = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/yasmin.nix
        ];
    };

    graham = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/graham.nix
          nixos-hardware.nixosModules.dell-poweredge-r7515
        ];
    };

    ryan = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/ryan.nix
        ];
    };

    mickey = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/mickey.nix
        ];
    };

    astrid = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/astrid.nix
        ];
    };

    dan = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/dan.nix
        ];
    };

    christina = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/christina.nix
        ];
    };

    jackson = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/jackson.nix
        ];
    };

    adelaide = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/adelaide.nix
        ];
    };

    wilfred = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/wilfred.nix
        ];
    };

    river = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/river.nix
        ];
    };

    jack = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/jack.nix
        ];
    };

    donna = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports = 
        computeNodeModules
        ++ [
          ./hosts/donna.nix
        ];
    };

    vislor = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports = 
        computeNodeModules
        ++ [
          ./hosts/vislor.nix
        ];
    };

    vicki = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports = 
        computeNodeModules
        ++ [
          ./hosts/vicki.nix
        ];
    };

    ruby = {
      nixpkgs.pkgs = pkgs-x86_64-linux.pkgsCross.riscv64;
      imports =
        computeNodeModules
        ++ [
          ./hosts/ruby.nix
        ];
    };

    xavier = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/xavier.nix
        ];
    };
    
    irene = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/irene.nix
        ];
      };

    tegan = {
      nixpkgs.pkgs = pkgs-x86_64-linux.pkgsCross.riscv64;
      imports =
        computeNodeModules
        ++ [
          nixos-hardware.nixosModules.milkv-pioneer
          ./hosts/tegan.nix
        ];
      };
    ian = {
        nixpkgs.pkgs = pkgs-x86_64-linux;
        imports =
                computeNodeModules
                ++ [
                 ./hosts/ian.nix
                ];
        };
    ace = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/ace.nix
        ];
    };

    joy = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/joy.nix
        ];
    };
    
    jamie = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/jamie.nix
        ];
    };

    martha = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/martha.nix
        ];
    };
    
    eliza = {
      nixpkgs.pkgs = pkgs-aarch64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/eliza.nix
        ];
    };

    steve = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/steve.nix
        ];
    };

    polly = {
      nixpkgs.pkgs = pkgs-x86_64-linux;
      imports =
        computeNodeModules
        ++ [
          ./hosts/polly.nix
        ];
    };
  };

  # Map over the modules to create nixosConfigurations
  flake.nixosConfigurations = nixpkgs.lib.mapAttrs (name: module:
    nixosSystem {
      modules = [ module ];
    }
  ) self.nixosModules // {
    install-iso-x86_64-linux = import ./pkgs/install-iso {
      inherit nixpkgs nixosSystem sops-nix inputs;
      pkgs = pkgs-x86_64-linux;
    };
    install-iso-aarch64-linux = import ./pkgs/install-iso {
      inherit nixpkgs nixosSystem sops-nix inputs;
      pkgs = pkgs-aarch64-linux;
    };
    # same installer as the iso, served by modules/netboot
    netboot-installer-x86_64-linux = import ./pkgs/install-iso {
      inherit nixpkgs nixosSystem sops-nix inputs;
      pkgs = pkgs-x86_64-linux;
      installer = "netboot/netboot-minimal.nix";
      extraModules = [ ./modules/netboot/zfs.nix ];
    };
    netboot-installer-aarch64-linux = import ./pkgs/install-iso {
      inherit nixpkgs nixosSystem sops-nix inputs;
      pkgs = pkgs-aarch64-linux;
      installer = "netboot/netboot-minimal.nix";
      extraModules = [ ./modules/netboot/zfs.nix ];
    };
  };
}
