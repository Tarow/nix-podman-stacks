{
  config,
  lib,
  ...
}: let
  name = "readeck";
  dbName = "${name}-db";
  cfg = config.nps.stacks.${name};
  storage = "${config.nps.storageBaseDir}/${name}";

  category = "General";
  description = "Read-it-later & Bookmarks";
  displayName = "Readeck";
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
        Path to the file containing the secret key used to derive signing and encryption keys.
        Can be generated with `openssl rand -hex 32`.
      '';
    };
    oidc = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable OIDC login with Authelia. This will register an OIDC client in Authelia
          and setup the necessary configuration.

          For details, see:

          - <https://readeck.org/en/docs/external-auth>
        '';
      };
      clientSecretFile = (import ../authelia/options.nix lib).clientSecretFile;
      clientSecretHash = (import ../authelia/options.nix lib).derivableClientSecretHash cfg.oidc.clientSecretFile;
      adminGroup = lib.mkOption {
        type = lib.types.str;
        default = "${name}_admin";
        description = "Users of this group will be assigned admin rights";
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

        See <https://readeck.org/en/docs/configuration>
      '';
      example = {
        READECK_LOG_LEVEL = "debug";
        READECK_MAIL_PASSWORD = {
          fromFile = "/run/secrets/readeck_mail_password";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nps.stacks.lldap.bootstrap.groups = lib.mkIf cfg.oidc.enable {
      ${cfg.oidc.adminGroup} = {};
      ${cfg.oidc.userGroup} = {};
    };

    nps.stacks.authelia = lib.mkIf cfg.oidc.enable {
      oidc.clients.${name} = {
        client_name = displayName;
        client_secret = cfg.oidc.clientSecretHash;
        public = false;
        authorization_policy = name;
        require_pkce = true;
        pkce_challenge_method = "S256";
        pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
        redirect_uris = [
          "${cfg.containers.${name}.traefik.serviceUrl}/login/oidc"
        ];
      };

      # Readeck assigns the "user" role to users without a matching group, so access has to be restricted on Authelia level
      settings.identity_providers.oidc.authorization_policies.${name} = {
        default_policy = "deny";
        rules = [
          {
            policy = config.nps.stacks.authelia.defaultAllowPolicy;
            subject = [
              "group:${cfg.oidc.adminGroup}"
              "group:${cfg.oidc.userGroup}"
            ];
          }
        ];
      };
    };

    services.podman.containers = {
      ${name} = {
        image = "codeberg.org/readeck/readeck:0.23.6";
        volumeMap.data = "${storage}/data:/readeck";

        extraEnv =
          {
            READECK_SERVER_BASE_URL = cfg.containers.${name}.traefik.serviceUrl;
            READECK_SECRET_KEY.fromFile = cfg.secretKeyFile;
          }
          // lib.optionalAttrs (cfg.db.type == "postgres") {
            READECK_DATABASE_SOURCE.fromTemplate = "postgres://${cfg.db.username}:{{ file.Read `${cfg.db.passwordFile}` }}@${dbName}:5432/${name}";
          }
          // lib.optionalAttrs cfg.oidc.enable {
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_NAME = "Authelia";
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_URL = config.nps.containers.authelia.traefik.serviceUrl;
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_CLIENT_ID = name;
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_CLIENT_SECRET.fromFile = cfg.oidc.clientSecretFile;
            # First matching group wins
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_GROUPS = "${cfg.oidc.adminGroup}=admin ${cfg.oidc.userGroup}=user";
            READECK_AUTH_OIDC_PROVIDERS_AUTHELIA_PROVISIONING = true;
          }
          // cfg.extraEnv;

        dependsOnContainer = lib.optional (cfg.db.type == "postgres") dbName;
        wantsContainer = lib.optional cfg.oidc.enable "authelia";
        stack = name;
        port = 8000;
        traefik.name = name;
        dashboard = {
          inherit category description;
          name = displayName;
          icon = "di:readeck";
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
