{ config, pkgs, ... }:
let
  mountPoint = "/run/borgbackup/k9";
  snapshot = "zroot/root/nixos@borg-k9";
  cleanup = ''
    ${pkgs.util-linux}/bin/umount ${mountPoint} 2>/dev/null || true
    ${pkgs.zfs}/bin/zfs destroy ${snapshot} 2>/dev/null || true
  '';
in
{
  sops.secrets.k9-borgbackup-ssh = { };
  sops.secrets.k9-borgbackup-password = { };

  systemd.services.borgbackup-job-k9.serviceConfig = {
    ReadWritePaths = [ "/var/log/telegraf" ];
    PrivateDevices = false; # ZFS needs access to /dev/zfs
    RuntimeDirectory = "borgbackup/k9";
  };

  services.borgbackup.jobs.k9 = {
    paths = [ "${mountPoint}/var/lib/k9/.hermes" ];
    exclude = map (d: "${mountPoint}/var/lib/k9/.hermes/${d}") [
      ".disk_reserve"
      "cache"
      "logs"
      "lsp"
    ];
    # see ../nfs/server.nix
    repo = "ssh://il1dsenixosbk@doctor.r:2222/mnt/backup/k9";
    encryption = {
      mode = "repokey";
      passCommand = "cat ${config.sops.secrets.k9-borgbackup-password.path}";
    };
    compression = "auto,zstd";
    startAt = "daily";
    environment.BORG_RSH = "ssh -i ${config.sops.secrets.k9-borgbackup-ssh.path}";
    environment.BORG_HOST_ID = "${config.networking.hostName}@borgbackup";
    # A snapshot keeps the SQLite databases consistent while hermes runs.
    preHook = ''
      ${cleanup}
      ${pkgs.zfs}/bin/zfs snapshot ${snapshot}
      ${pkgs.util-linux}/bin/mount -t zfs -o ro ${snapshot} ${mountPoint}
    '';
    postHook = ''
      ${cleanup}
      cat > /var/log/telegraf/borgbackup-job-k9.service <<EOF
      task,frequency=daily last_run=$(date +%s)i,exit_status=''${exitStatus}i
      EOF
    '';
    prune.keep = {
      within = "1d";
      daily = 7;
      weekly = 4;
    };
  };
}
