{
  config,
  lib,
  ...
}: let
  name = "windshift";
  dbName = "${name}-db";
  cfg = config.nps.stacks.${name};
  storage = "${config.nps.storageBaseDir}/${name}";

  category = "General";
  description = "Work Management";
  displayName = "Windshift";
in {
  imports = import ../mkAliases.nix config lib name [
    name
    dbName
  ];

  options.nps.stacks.${name} = {
    enable = lib.mkEnableOption name;
    secretKeyFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        Path to the file containing the secret used for session signing and encryption of stored credentials.
        Can be generated with `openssl rand -hex 32`.
      '';
    };
    oidc = {
      registerClient = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to register a Windshift OIDC client in Authelia.
          If enabled you need to provide a hashed secret in the `clientSecretHash` option.

          To enable OIDC Login for Windshift, you will have to add the SSO provider in the Web UI.
          The slug of the provider has to match the `providerSlug` option.

          For details, see:

          - <https://windshift.sh/docs>
        '';
      };
      clientSecretHash = (import ../authelia/options.nix lib).clientSecretHash;
      providerSlug = lib.mkOption {
        type = lib.types.strMatching "[a-z0-9-]+";
        default = "authelia";
        description = ''
          Slug of the SSO provider that is configured in the Windshift UI.
          It is part of the callback URL that will be registered in Authelia.
        '';
      };
      userGroup = lib.mkOption {
        type = lib.types.str;
        default = "${name}_user";
        description = "Users of this group will be able to log in";
      };
    };
    db = {
      type = lib.mkOption {
        type = lib.types.enum [
          "sqlite"
          "postgres"
        ];
        default = "sqlite";
        description = ''
          Type of the database to use.
          Can be set to "sqlite" or "postgres".
          If set to "postgres", the `passwordFile` option must be set.
        '';
      };
      username = lib.mkOption {
        type = lib.types.str;
        default = name;
        description = ''
          The PostgreSQL user to use for the database.
          Only used if db.type is set to "postgres".
        '';
      };
      passwordFile = lib.mkOption {
        type = lib.types.path;
        description = ''
          The file containing the PostgreSQL password for the database.
          Only used if db.type is set to "postgres".
        '';
      };
    };
    extraEnv = lib.mkOption {
      type = (import ../types.nix lib).extraEnv;
      default = {};
      description = ''
        Extra environment variables to set for the container.
        Variables can be either set directly or sourced from a file (e.g. for secrets).

        See <https://github.com/Windshiftapp/windshift/blob/main/deploy/.env.example>
      '';
      example = {
        SESSION_IP_BINDING = "strict";
        WINDSHIFT_METRICS_TOKEN = {
          fromFile = "/run/secrets/windshift_metrics_token";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nps.stacks.lldap.bootstrap.groups = lib.mkIf cfg.oidc.registerClient {
      ${cfg.oidc.userGroup} = {};
    };

    nps.stacks.authelia = lib.mkIf cfg.oidc.registerClient {
      oidc.clients.${name} = {
        client_name = displayName;
        client_secret = cfg.oidc.clientSecretHash;
        public = false;
        authorization_policy = name;
        claims_policy = name;
        require_pkce = true;
        pkce_challenge_method = "S256";
        pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
        redirect_uris = [
          "${cfg.containers.${name}.traefik.serviceUrl}/api/sso/callback/${cfg.oidc.providerSlug}"
        ];
      };

      # Windshift only reads the user info from the ID token
      settings.identity_providers.oidc.claims_policies.${name}.id_token = [
        "email"
        "email_verified"
        "preferred_username"
        "name"
      ];

      # Windshift doesn't support group mapping, so access has to be restricted on Authelia level
      settings.identity_providers.oidc.authorization_policies.${name} = {
        default_policy = "deny";
        rules = [
          {
            policy = config.nps.stacks.authelia.defaultAllowPolicy;
            subject = "group:${cfg.oidc.userGroup}";
          }
        ];
      };
    };

    services.podman.containers = {
      ${name} = {
        image = "ghcr.io/windshiftapp/windshift:v0.9.6";
        user = "${toString config.nps.defaultUid}:${toString config.nps.defaultGid}";
        volumeMap = {
          data = "${storage}/data:/data";
          attachments = "${storage}/data/attachments:/data/attachments";
        };

        extraEnv =
          {
            BASE_URL = cfg.containers.${name}.traefik.serviceUrl;
            SSO_SECRET.fromFile = cfg.secretKeyFile;
            USE_PROXY = true;
            PROXY_TRUST_MODE = "strict";
            ADDITIONAL_PROXIES = config.nps.stacks.traefik.ip4;
          }
          // lib.optionalAttrs (cfg.db.type == "postgres") {
            DB_TYPE = "postgres";
            POSTGRES_HOST = dbName;
            POSTGRES_PORT = 5432;
            POSTGRES_DB = name;
            POSTGRES_USER = cfg.db.username;
            POSTGRES_PASSWORD.fromFile = cfg.db.passwordFile;
            POSTGRES_SSLMODE = "disable";
          }
          // cfg.extraEnv;

        # The image is built from scratch and doesn't contain a /tmp directory
        extraConfig.Container.Tmpfs = "/tmp:exec,size=64M";

        dependsOnContainer = lib.optional (cfg.db.type == "postgres") dbName;
        wantsContainer = lib.optional cfg.oidc.registerClient "authelia";
        stack = name;
        port = 8080;
        traefik.name = name;
        dashboard = {
          inherit category description;
          name = displayName;
          icon = "di:windshift";
        };
      };

      ${dbName} = lib.mkIf (cfg.db.type == "postgres") {
        image = "docker.io/postgres:18";
        volumeMap.data = "${storage}/postgres:/var/lib/postgresql";
        extraEnv = {
          POSTGRES_DB = name;
          POSTGRES_USER = cfg.db.username;
          POSTGRES_PASSWORD.fromFile = cfg.db.passwordFile;
        };

        extraConfig.Container = {
          Notify = "healthy";
          HealthCmd = "pg_isready -d ${name} -U ${cfg.db.username}";
          HealthInterval = "10s";
          HealthTimeout = "10s";
          HealthRetries = 5;
          HealthStartPeriod = "10s";
          HealthOnFailure = "kill";
        };

        stack = name;
        dashboard = {
          inherit category;
          name = "Postgres";
          icon = "di:postgres";
          parent = name;
        };
      };
    };
  };
}
