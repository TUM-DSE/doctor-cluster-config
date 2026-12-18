{ pkgs, ... }:
# Linux registers only one console per driver and boards differ in which
# serial port the BMC redirects (IPMI SOL). Show the boot log on the other
# ports and start a getty there once the machine is up.
let
  ports = pkgs.writeShellScript "serial-ports" ''
    for port in /sys/class/tty/ttyS* /sys/class/tty/ttyAMA*; do
      # type 0 are ports without an UART behind them
      if [ "$(cat "$port/type" 2>/dev/null || echo 0)" != 0 ]; then
        basename "$port"
      fi
    done
  '';
in
{
  services.udev.extraRules = ''
    # Kernel consoles already show the log. Their getty starts at boot and
    # conflicts with serial-log@.
    SUBSYSTEM=="tty", KERNEL=="ttyS*|ttyAMA*", ATTR{type}!="0", PROGRAM!="${pkgs.gnugrep}/bin/grep -qw %k /sys/class/tty/console/active", ENV{SYSTEMD_WANTS}+="serial-log@%k.service"
  '';

  systemd.services."serial-log@" = {
    description = "Boot log on %I";
    unitConfig = {
      DefaultDependencies = false;
      After = [ "systemd-journald.service" ];
      # Starting the getty takes over the port.
      Conflicts = [
        "serial-getty@%i.service"
        "shutdown.target"
      ];
      Before = [
        "serial-getty@%i.service"
        "shutdown.target"
      ];
    };
    path = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.systemd
    ];
    serviceConfig = {
      ExecStart = "${pkgs.writeShellScript "serial-log" ''
        # Nothing may be connected. Do not wait for a carrier and ignore flow
        # control, which line noise could trigger.
        stty -F "/dev/$1" 115200 clocal -crtscts -ixon -ixoff
        exec > "/dev/$1"

        # At 115200 baud printing the full log takes longer than the boot.
        # Print the warnings so far and continue live.
        journal=(journalctl --boot --no-pager --no-hostname --output=short-monotonic)
        # Taken first, so that no line is lost in between.
        now=$(journalctl --boot --lines=0 --show-cursor --output=cat | sed -n 's/^-- cursor: //p')
        stop=
        trap stop=1 TERM
        printf '\r\n[serial-log] warnings so far, then the live log until the login prompt\r\n'
        "''${journal[@]}" --priority=warning
        if [[ -n $stop ]]; then
          exit 0
        fi
        exec "''${journal[@]}" --follow --after-cursor="$now"
      ''} %I";
      # Signal only the shell, so that the warnings are printed in full
      # before the getty takes over.
      KillMode = "mixed";
      # A port that never drains must not hold up the login prompt for long.
      TimeoutStopSec = 10;
    };
  };

  # udev cannot pull these in together with serial-log@. systemd refuses to
  # start conflicting units in one transaction.
  systemd.services.serial-gettys = {
    description = "Login prompts on all serial ports";
    wantedBy = [ "getty.target" ];
    after = [ "systemd-user-sessions.service" ];
    before = [ "getty.target" ];
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for port in $(${ports}); do
        # e.g. masked on the console of VM tests
        systemctl start --no-block "serial-getty@$port.service" || true
      done
    '';
  };
}
