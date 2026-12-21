{
  config,
  lib,
  pkgs,
  ...
}:
let
  # "Temporarily" disabling these tends to stick for months. A pause
  # therefore carries its own end date, checked when the unit runs, so it
  # lapses without anyone remembering to send a PR.
  pauseOption =
    what:
    lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "[0-9]{4}-[0-9]{2}-[0-9]{2}");
      default = null;
      example = "2026-10-01";
      description = "Skip ${what} until this date (YYYY-MM-DD, exclusive). Leave a comment saying why.";
    };
in
{
  options.dse = {
    autoUpgrade.pauseUntil = pauseOption "switching to the latest master build";
    autoReboot.pauseUntil = pauseOption "the monthly reboot into a new kernel";
  };

  config = {
    # Fetch and apply system updates from buildbot CI
    # Adapted from: https://github.com/nix-community/infra/blob/master/modules/nixos/common/update.nix
    systemd.services.auto-upgrade = {
      restartIfChanged = false;
      unitConfig.X-StopOnRemoval = false;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "30s";
        Type = "oneshot";
      };
      path = [
        config.nix.package
        config.systemd.package
        pkgs.coreutils
        pkgs.curl
        pkgs.util-linux
      ];
      environment = {
        PAUSE_UNTIL = config.dse.autoUpgrade.pauseUntil;
        # nixbot publishes under checks.<buildPlatform.system>, not the runtime arch.
        NIX_SYSTEM = pkgs.stdenv.buildPlatform.system;
      };
      script = builtins.readFile ./auto-upgrade.sh;
    };

    systemd.timers.auto-upgrade = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5m";
        OnUnitInactiveSec = "1d";
      };
    };

    # Reboot on the last Saturday of each month if kernel or nvidia driver changed
    systemd.timers.auto-reboot.timerConfig.RandomizedDelaySec = 60 * 20;

    systemd.services.auto-reboot = {
      path = [
        pkgs.coreutils
        pkgs.systemd
        pkgs.util-linux
      ];
      startAt = "Sat *-*~07/1"; # Last Saturday of the month
      environment.PAUSE_UNTIL = config.dse.autoReboot.pauseUntil;
      script = builtins.readFile ./auto-reboot.sh;
    };

    assertions =
      map
        (u: {
          message = "Do not disable ${u.unit}; set dse.${u.option}.pauseUntil = \"YYYY-MM-DD\" instead so it comes back by itself.";
          assertion = config.systemd.services.${u.unit}.enable && config.systemd.timers.${u.unit}.enable;
        })
        [
          {
            unit = "auto-upgrade";
            option = "autoUpgrade";
          }
          {
            unit = "auto-reboot";
            option = "autoReboot";
          }
        ];
  };
}
