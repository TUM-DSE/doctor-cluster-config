{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.litellm;
  # Every host listed here has to import ../vllm.nix. Hosts whose vLLM is stopped
  # can stay in the list: LiteLLM retries elsewhere and puts them on cooldown.
  # Only the lowest order that is up gets requests.
  backends = {
    steve = 1;
    jamie = 1;
    polly = 1;
    jack = 2; # A40, queues at 8 requests
  };
  models = [
    "qwen4-35b-a3b"
    "qwen"
  ];
in
{
  # Needs services.litellm.environmentFile with LITELLM_MASTER_KEY,
  # LITELLM_SALT_KEY and VLLM_API_KEY (see ./secrets.nix).
  services.litellm = {
    enable = true;
    package = import ./package.nix { inherit pkgs; };
    environment = {
      DATABASE_URL = "postgresql://litellm@localhost/litellm?host=/run/postgresql";
      PRISMA_QUERY_ENGINE_BINARY = "${pkgs.prisma-engines_6}/bin/query-engine";
      DISABLE_SCHEMA_UPDATE = "true";
      HOME = cfg.stateDir;
    };
    # uvicorn binds "::" as IPv6-only; an empty host listens on IPv4 and IPv6.
    host = "";
    port = 4000;
    openFirewall = true;
    settings = {
      model_list = lib.concatMap (
        model:
        lib.mapAttrsToList (host: order: {
          model_name = model;
          litellm_params = {
            model = "hosted_vllm/${model}";
            api_base = "http://${host}.dos.cit.tum.de:8000/v1";
            api_key = "os.environ/VLLM_API_KEY";
            inherit order;
          };
        }) backends
      ) models;
      router_settings = {
        routing_strategy = "least-busy";
        # Keep a conversation on the host that has its prefix in the KV cache.
        optional_pre_call_checks = [ "session_affinity" ];
        # A stopped host fails twice before it goes on cooldown, so allow enough
        # retries to get past three of them.
        num_retries = 6;
        allowed_fails = 1;
        cooldown_time = 60;
      };
    };
  };

  systemd.services.litellm = {
    requires = [ "postgresql.target" ];
    after = [ "postgresql.target" ];
    # The prisma client detects its platform with it.
    path = [ pkgs.openssl ];
    # Refuses changes that would lose data.
    serviceConfig.ExecStartPre = lib.mkAfter [
      "${lib.getExe pkgs.prisma_6} db push --skip-generate --schema ${cfg.package}/${pkgs.python3.sitePackages}/litellm/proxy/schema.prisma"
    ];
  };

  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_18;
    ensureDatabases = [ "litellm" ];
    ensureUsers = [
      {
        name = "litellm";
        ensureDBOwnership = true;
      }
    ];
  };
  services.postgresqlBackup = {
    enable = true;
    databases = [ "litellm" ];
  };
}
