{ lib, ... }:
let
  # Every host listed here has to import ./vllm.nix. Hosts whose vLLM is stopped
  # can stay in the list: LiteLLM retries elsewhere and puts them on cooldown.
  # least-busy resolves ties in list order, so put the fastest GPU first.
  backends = [
    "steve"
    "jamie"
    "jack"
  ];
  models = [
    "qwen4-35b-a3b"
    "qwen"
  ];
in
{
  services.litellm = {
    enable = true;
    # uvicorn binds "::" as IPv6-only; an empty host listens on IPv4 and IPv6.
    host = "";
    port = 4000;
    openFirewall = true;
    settings = {
      model_list = lib.concatMap (
        model:
        map (host: {
          model_name = model;
          litellm_params = {
            model = "hosted_vllm/${model}";
            api_base = "http://${host}.dos.cit.tum.de:8000/v1";
          };
        }) backends
      ) models;
      router_settings = {
        routing_strategy = "least-busy";
        # Keep a conversation on the host that has its prefix in the KV cache.
        optional_pre_call_checks = [ "session_affinity" ];
        # A stopped host fails twice before it goes on cooldown, so allow enough
        # retries to get past two of them.
        num_retries = 4;
        allowed_fails = 1;
        cooldown_time = 60;
      };
    };
  };
}
