# Runs on doctor. Only the two API routes skip authelia, they need a LiteLLM
# key instead. jack.r is reached through tinc, which encrypts the traffic.
{ config, lib, ... }:
let
  domain = "llm.dos.cit.tum.de";
in
{
  sops.secrets.llm-keys-proxy-secret.sopsFile = ./secrets.yml;
  sops.templates."llm-keys-nginx.conf" = {
    content = ''
      proxy_set_header X-Proxy-Secret "${config.sops.placeholder.llm-keys-proxy-secret}";
    '';
    owner = config.services.nginx.user;
    reloadUnits = [ "nginx.service" ];
  };

  services.authelia.instances.main.settings.access_control.rules = [
    {
      domain = [ domain ];
      policy = "one_factor";
    }
  ];

  services.nginx.virtualHosts.${domain} = {
    forceSSL = true;
    enableACME = true;
    authelia = true;
    locations = {
      "/" = {
        proxyPass = "http://jack.r:4001";
        extraConfig = ''
          include ${config.sops.templates."llm-keys-nginx.conf".path};
        '';
      };
    }
    // lib.genAttrs [ "= /v1/models" "= /v1/chat/completions" ] (_: {
      proxyPass = "http://jack.r:4000";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 1h;
        client_max_body_size 100m;
      '';
    });
  };
}
