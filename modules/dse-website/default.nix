{ pkgs, ... }:

let
  stateDir = "/var/lib/dse-website";
in
{
  users.users.dse-website = {
    isSystemUser = true;
    group = "dse-website";
  };
  users.groups.dse-website = { };

  systemd.services.dse-website-mirror = {
    description = "Mirror dse.in.tum.de (WordPress) into a static site";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = "dse-website";
      Group = "dse-website";
      StateDirectory = "dse-website";
      # nginx (user "nginx") reads the mirror, so it must be world-readable.
      StateDirectoryMode = "0755";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
      RestrictSUIDSGID = true;
    };
    script = ''
      exec ${pkgs.python3}/bin/python3 ${./mirror.py} ${stateDir}
    '';
  };

  systemd.timers.dse-website-mirror = {
    description = "Refresh the static dse.in.tum.de mirror";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "hourly";
      RandomizedDelaySec = "10m";
      Persistent = true;
    };
  };

  services.nginx.virtualHosts."dse.in.tum.de" = {
    # TODO(cutover): once DNS for dse.in.tum.de points at this host, turn on
    #   forceSSL = true;
    #   enableACME = true;
    # (the ACME HTTP-01 challenge only succeeds after the switch).
    root = "${stateDir}/current";
    locations."/".tryFiles = "$uri $uri/index.html =404";
  };
}
