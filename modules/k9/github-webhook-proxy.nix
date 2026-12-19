{ lib, ... }:
{
  # GitHub cannot reach jack; K-9 verifies the signature itself.
  services.nginx.virtualHosts."buildbot.dse.in.tum.de".locations."= /k9/github" = {
    proxyPass = "http://jack.dos.cit.tum.de:8644";
    extraConfig = ''
      rewrite ^ /webhooks/github-$http_x_github_event break;
      ${lib.concatMapStrings (ip: "allow ${ip};\n") (lib.importJSON ./github-hook-ips.json)}
      deny all;
    '';
  };
}
