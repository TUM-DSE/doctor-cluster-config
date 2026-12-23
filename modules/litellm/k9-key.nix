# Registers K-9's key, whose value comes from sops, in LiteLLM's database.
{ config, pkgs, ... }:
{
  systemd.services.litellm-k9-key = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "litellm.service" ];
    after = [ "litellm.service" ];
    path = [ pkgs.curl ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "10min";
      DynamicUser = true;
      EnvironmentFile = config.services.litellm.environmentFile;
    };
    script = ''
      url=http://127.0.0.1:${toString config.services.litellm.port}
      curl -sSf --retry 200 --retry-delay 2 --retry-connrefused $url/health/liveliness
      # --variable keeps the keys out of the process list
      curl -sf -o /dev/null --variable %LITELLM_K9_KEY \
        --expand-header 'Authorization: Bearer {{LITELLM_K9_KEY}}' $url/v1/models ||
      curl -sSf -o /dev/null --variable %LITELLM_K9_KEY --variable %LITELLM_MASTER_KEY \
        --expand-header 'Authorization: Bearer {{LITELLM_MASTER_KEY}}' \
        --expand-json '{"key": "{{LITELLM_K9_KEY}}", "key_alias": "k9", "user_id": "k9"}' \
        $url/key/generate
    '';
  };
}
