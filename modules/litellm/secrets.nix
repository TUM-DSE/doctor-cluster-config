{ config, ... }:
let
  inherit (config.sops) placeholder;
in
{
  sops.secrets.litellm-master-key.sopsFile = ./secrets.yml;
  sops.secrets.litellm-salt-key.sopsFile = ./secrets.yml;
  sops.secrets.litellm-k9-key.sopsFile = ./secrets.yml;
  sops.secrets.llm-keys-proxy-secret.sopsFile = ../llm-keys/secrets.yml;
  sops.secrets.vllm-api-key.sopsFile = ../vllm-secrets.yml;

  sops.templates."litellm.env" = {
    content = ''
      LITELLM_MASTER_KEY=${placeholder.litellm-master-key}
      LITELLM_SALT_KEY=${placeholder.litellm-salt-key}
      VLLM_API_KEY=${placeholder.vllm-api-key}
      LITELLM_K9_KEY=${placeholder.litellm-k9-key}
    '';
    restartUnits = [ "litellm.service" ];
  };
  services.litellm.environmentFile = config.sops.templates."litellm.env".path;

  sops.templates."llm-keys.env" = {
    content = ''
      LITELLM_MASTER_KEY=${placeholder.litellm-master-key}
      LLM_KEYS_PROXY_SECRET=${placeholder.llm-keys-proxy-secret}
    '';
    restartUnits = [ "llm-keys.service" ];
  };
  dse.llmKeys.environmentFile = config.sops.templates."llm-keys.env".path;
}
