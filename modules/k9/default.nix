{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
# K-9: a Hermes agent answering in the chair's Slack, backed by the Qwen
# served on this host (see ./vllm.nix).
let
  hermes = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.hermes-agent;
  stateDir = "/var/lib/k9";
  uid = 850;
  # Replace with the real ID once the #applications channel exists.
  applicationsChannelId = "C0APPLICATIONS_PLACEHOLDER";
  applicationsConfig = {
    model.model = "qwen";
    platform_toolsets.slack = [ "file" ];
  };
  # Slack IDs of the members of #general-private
  chairMembers = [
    "U012SB3TC6T"
    "U014GHH8NF3"
    "U01C4EVLW7R"
    "U01GLBNQX0D"
    "U01L40V9Z17"
    "U01NYJSMMH6"
    "U01PUA17TL2"
    "U01SYNLCNBX"
    "U01T6Q7SX7B"
    "U020BB21A7P"
    "U021CLNPY0N"
    "U0277411FQS"
    "U02RGS7FZ8T"
    "U02TUS0RJJ3"
    "U02V0CF5RU2"
    "U033DUK89UM"
    "U0360AUGKT6"
    "U037L7TBTFS"
    "U047WFJ7VGF"
    "U048LHE84PN"
    "U0495F91717"
    "U04DBLL4Z7H"
    "U050ML0J2P3"
    "U05MSDLVBFX"
    "U06EEFKGPUH"
    "U06HMJV6BHD"
    "U06LU90E59C"
    "U074ST9720G"
    "U074VB24NBY"
    "U07AR5269TR"
    "U07UQ0F9H4H"
    "U08036PQM9A"
    "U08114WR50A"
    "U08TY714NJK"
    "U0BQSNH1HPX"
    "URPDTPK36"
    "UT20LU6TC"
    "UTEQD7WBX"
  ];
  # One route per X-GitHub-Event; `what` holds the text, `on` the number.
  githubRoute = what: on: {
    filters = [
      {
        field = "action";
        "in" = [
          "created"
          "submitted"
        ];
      }
      # Only people with rights on the repository may talk to K-9.
      {
        field = "${what}.author_association";
        "in" = [
          "OWNER"
          "MEMBER"
          "COLLABORATOR"
        ];
      }
      {
        field = "sender.login";
        not_equals = "tum-k9-bot";
      }
      {
        any = [
          {
            field = "${what}.body";
            contains = "@tum-k9-bot";
          }
          {
            field = "${on}.user.login";
            equals = "tum-k9-bot";
          }
        ];
      }
    ];
    prompt = ''
      {sender.login} wrote on {repository.full_name}#{${on}.number} "{${on}.title}":
      {${what}.html_url}

      {${what}.body}

      Your final answer is posted there as a comment, do not post it yourself.
    '';
    skills = [ "github-pr" ];
    toolsets = [
      "terminal"
      "file"
      "skills"
    ];
    deliver = "github_comment";
    deliver_extra = {
      repo = "{repository.full_name}";
      pr_number = "{${on}.number}";
    };
  };
in
{
  sops.secrets = lib.genAttrs [
    "k9-slack-bot-token"
    "k9-slack-app-token"
    "k9-github-token"
    "k9-grafana-token"
    "k9-nixbot-token"
    "k9-webhook-secret"
  ] (_: { });

  # hermes strips tokens from the agent's shell, so gh and nbo get config files.
  sops.templates."k9-gh-hosts.yml" = {
    content = builtins.toJSON {
      "github.com" = {
        user = "tum-k9-bot";
        oauth_token = config.sops.placeholder.k9-github-token;
        git_protocol = "https";
      };
    };
    owner = "k9";
  };

  sops.templates."k9-nixbot-hosts.toml" = {
    content = ''
      ["https://buildbot.dse.in.tum.de"]
      token = "${config.sops.placeholder.k9-nixbot-token}"
    '';
    owner = "k9";
  };

  sops.templates."k9.env" = {
    content = ''
      SLACK_BOT_TOKEN=${config.sops.placeholder.k9-slack-bot-token}
      SLACK_APP_TOKEN=${config.sops.placeholder.k9-slack-app-token}
      GRAFANA_TOKEN=${config.sops.placeholder.k9-grafana-token}
      WEBHOOK_SECRET=${config.sops.placeholder.k9-webhook-secret}
    '';
    restartUnits = [ "container@k9.service" ];
  };

  users.users.k9 = {
    isSystemUser = true;
    group = "k9";
    inherit uid;
  };
  users.groups.k9.gid = uid;

  # GitHub webhooks, relayed by ./github-webhook-proxy.nix
  networking.firewall.allowedTCPPorts = [ 8644 ];

  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 k9 k9 -"
    "d ${stateDir}/.config 0700 k9 k9 -"
    "d ${stateDir}/.config/gh 0700 k9 k9 -"
    "d ${stateDir}/.config/nixbot 0700 k9 k9 -"
  ];

  containers.k9 = {
    autoStart = true;
    # vLLM listens on the host's loopback
    privateNetwork = false;

    bindMounts.${stateDir} = {
      hostPath = stateDir;
      isReadOnly = false;
    };

    bindMounts."${stateDir}/.config/gh/hosts.yml" = {
      hostPath = config.sops.templates."k9-gh-hosts.yml".path;
      isReadOnly = true;
    };
    bindMounts."${stateDir}/.config/nixbot/hosts.toml" = {
      hostPath = config.sops.templates."k9-nixbot-hosts.toml".path;
      isReadOnly = true;
    };
    bindMounts."/run/k9.env" = {
      hostPath = config.sops.templates."k9.env".path;
      isReadOnly = true;
    };

    config = {
      system.stateVersion = "26.05";

      users.users.k9 = {
        isSystemUser = true;
        group = "k9";
        inherit uid;
        home = stateDir;
      };
      users.groups.k9.gid = uid;

      environment.systemPackages = with pkgs; [
        hermes
        curl
        fd
        file
        gh
        inputs.nixbot.packages.${pkgs.stdenv.hostPlatform.system}.nixbot-cli
        htmlq
        jq
        python3
        ripgrep
        tree
        unzip
        w3m
        wget
        which
        yq-go
        zip
      ];

      programs.git = {
        enable = true;
        config = {
          user.name = "K-9";
          user.email = "joerg.k9@thalheim.io";
          credential."https://github.com".helper = "!gh auth git-credential";
        };
      };

      # The host's nix daemon socket is bind-mounted into the container.
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      environment.variables.NIX_REMOTE = "daemon";

      systemd.tmpfiles.rules = [
        "d ${stateDir}/.hermes 0750 k9 k9 -"
        "L+ ${stateDir}/.hermes/SOUL.md - - - - ${./SOUL.md}"
        "L+ ${stateDir}/.hermes/config.yaml - - - - ${
          pkgs.writers.writeYAML "hermes-config.yaml" {
            platforms.slack.gateway_restart_notification = false;
            # Forwarded applications wake the bot without an @mention.
            platforms.slack.extra.free_response_channels = [ applicationsChannelId ];
            model.model = "qwen";
            # vLLM needs several minutes to load the model after a reboot;
            # the default 5 recovery cycles (~4 min) give up too early.
            agent.auto_recovery_cycles = 12;
            platforms.webhook = {
              enabled = true;
              extra.routes = {
                github-issue_comment = githubRoute "comment" "issue";
                github-pull_request_review_comment = githubRoute "comment" "pull_request";
                github-pull_request_review = githubRoute "review" "pull_request";
              };
            };
            skills.external_dirs = [
              "${./skills}"
              "${pkgs.linkFarm "nixbot-skills" { nixbot-cli = "${inputs.nixbot}/nixbot_cli/skill"; }}"
            ];
            gateway.multiplex_profiles = true;
            profile_routes = [ {
              platform = "slack";
              profile = "applications";
              chat_id = applicationsChannelId;
            } ];
          }
        }"
        "d ${stateDir}/.hermes/profiles/applications 0750 k9 k9 -"
        "L+ ${stateDir}/.hermes/profiles/applications/config.yaml - - - - ${
          pkgs.writers.writeYAML "applications-config.yaml" applicationsConfig
        }"
        "L+ ${stateDir}/.hermes/profiles/applications/SOUL.md - - - - ${./SOUL-applications.md}"
      ];

      systemd.services.hermes = {
        description = "K-9 Slack gateway (Hermes agent)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = [
          hermes
          "/run/current-system/sw"
        ];
        environment = {
          TZ = "Europe/Berlin";
          NIX_REMOTE = "daemon";
          HOME = stateDir;
          HERMES_HOME = "${stateDir}/.hermes";
          HERMES_INFERENCE_PROVIDER = "vllm";
          CUSTOM_BASE_URL = "http://[::1]:8000/v1";
          # hermes only sends OPENAI_API_KEY to the host named here.
          OPENAI_BASE_URL = "http://[::1]:8000/v1";
          # vLLM runs without authentication
          OPENAI_API_KEY = "none";
          HERMES_MODEL = "qwen";
          GRAFANA_URL = "https://grafana.dos.cit.tum.de";
          NIXBOT_URL = "https://buildbot.dse.in.tum.de";
          # #social-servers
          SLACK_HOME_CHANNEL = "C04ATQEJ9EW";
          SLACK_HOME_CHANNEL_NAME = "social-servers";
          SLACK_ALLOWED_USERS = lib.concatStringsSep "," chairMembers;
        };
        serviceConfig = {
          User = "k9";
          Group = "k9";
          WorkingDirectory = stateDir;
          EnvironmentFile = "/run/k9.env";
          Restart = "on-failure";
          RestartSec = 30;
          ExecStart = "${lib.getExe hermes} gateway run";
        };
      };
    };
  };
}
