# https://llm.dos.cit.tum.de: people create their own LiteLLM keys here. The
# login happens on doctor (./reverse-proxy.nix).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dse.llmKeys;
  environment.LLM_KEYS_CONFIG = pkgs.writers.writeJSON "llm-keys.json" {
    host = "::";
    port = 4001;
    litellm_url = "http://127.0.0.1:${toString config.services.litellm.port}";
    public_url = "https://llm.dos.cit.tum.de";
    models = [
      "qwen"
      "qwen4-35b-a3b"
    ];
    max_keys = 3;
    rpm_limit = 60;
    max_parallel_requests = 8;
  };
  serviceConfig = {
    EnvironmentFile = cfg.environmentFile;
    DynamicUser = true;
  };
in
{
  options.dse.llmKeys = {
    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "File with LITELLM_MASTER_KEY and LLM_KEYS_PROXY_SECRET.";
    };
    listMembers = lib.mkOption {
      type = lib.types.package;
      description = "Program printing the uid of everybody who may have a key as LDIF.";
      # Same people as in authelia's users_filter (../monitoring/authelia.nix).
      default = pkgs.writeShellScript "list-chair-members" ''
        exec ${pkgs.openldap}/bin/ldapsearch -x -LLL -o nettimeout=30 \
          -H ldaps://ldap.cit.tum.de -b ou=users,ou=dir,dc=cit,dc=tum,dc=de \
          '(&(objectClass=rbgAccount)(rbgOrgZug=DOS))' uid
      '';
    };
  };

  config = {
    systemd.services.llm-keys = {
      description = "Self-service page for LiteLLM keys";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      inherit environment;
      serviceConfig = serviceConfig // {
        ExecStart = "${lib.getExe pkgs.python3} ${./llm_keys.py}";
        Restart = "on-failure";
      };
    };

    # Keys do not expire, so block them once their owner has left the chair.
    systemd.services.llm-keys-block-departed = {
      description = "Block LiteLLM keys of people who left";
      after = [ "litellm.service" ];
      startAt = "daily";
      inherit environment;
      serviceConfig = serviceConfig // {
        Type = "oneshot";
      };
      # Not a single pipeline, so that a failing query stops here.
      script = ''
        members=$(${cfg.listMembers})
        printf '%s\n' "$members" | ${lib.getExe pkgs.python3} ${./llm_keys.py} block-departed
      '';
    };
    systemd.timers.llm-keys-block-departed.timerConfig.Persistent = true;
  };
}
