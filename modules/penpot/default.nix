{
  config,
  lib,
  ...
}: let
  name = "penpot";
  backendName = "${name}-backend";
  exporterName = "${name}-exporter";
  adminConsoleName = "${name}-admin-console";
  mcpName = "${name}-mcp";
  dbName = "${name}-db";
  valkeyName = "${name}-valkey";

  cfg = config.nps.stacks.${name};
  storage = "${config.nps.storageBaseDir}/${name}";

  category = "General";
  description = "Design & Prototyping Platform";
  displayName = "Penpot";

  publicUrl = cfg.containers.${name}.traefik.serviceUrl;
  internalUrl = "http://${name}:8080";
  adminConsoleUrl = "http://${adminConsoleName}:3000";
  redisUrl = "redis://${valkeyName}/0";

  flags = lib.concatStringsSep " " (
    ["disable-email-verification" "enable-prepl-server"]
    ++ lib.optional cfg.enableMcp "enable-mcp"
    ++ lib.optionals cfg.oidc.enable [
      "enable-login-with-oidc"
      "enable-oidc-registration"
      "disable-registration"
    ]
    ++ cfg.flags
  );

  dbEnv = {
    PENPOT_DATABASE_URI = "postgresql://${dbName}/${name}";
    PENPOT_DATABASE_USERNAME = cfg.db.username;
    PENPOT_DATABASE_PASSWORD.fromFile = cfg.db.passwordFile;
  };

  # Frontend and backend share the assets directory and both run as a fixed user
  userNS = "keep-id:uid=1001,gid=1001";
in {
  imports = import ../mkAliases.nix config lib name [
    name
    backendName
    exporterName
    adminConsoleName
    mcpName
    dbName
    valkeyName
  ];

  options.nps.stacks.${name} = {
    enable = lib.mkEnableOption name;
    enableMcp = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to enable the MCP server, which lets AI agents read and edit Penpot files.

        See <https://help.penpot.app/technical-guide/configuration/#mcp>
      '';
    };
    secretKeyFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        Path to the file containing the master key from which session, invitation and other keys are derived.
        Can be generated using `openssl rand -hex 64`

        See <https://help.penpot.app/technical-guide/configuration/#secret-key>
      '';
    };
    flags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["enable-smtp" "disable-registration"];
      description = ''
        Additional flags that will be passed to the containers as `PENPOT_FLAGS`.
        They are appended to the flags set by this module, so they take precedence.

        See <https://help.penpot.app/technical-guide/configuration/>
      '';
    };
    extraEnv = lib.mkOption {
      type = (import ../types.nix lib).extraEnv;
      default = {};
      description = ''
        Extra environment variables to set for the backend container.
        Variables can be either set directly or sourced from a file (e.g. for secrets).

        See <https://help.penpot.app/technical-guide/configuration/>
      '';
      example = {
        PENPOT_SMTP_HOST = "smtp.example.com";
        PENPOT_SMTP_PASSWORD = {
          fromFile = "/run/secrets/smtp_password";
        };
      };
    };
    oidc = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable OIDC login with Authelia. This will register an OIDC client in Authelia
          and setup the necessary configuration.
          Public registration with email and password will be disabled.

          For details, see:

          - <https://help.penpot.app/technical-guide/configuration/#openid-connect>
        '';
      };
      clientSecretFile = (import ../authelia/options.nix lib).clientSecretFile;
      clientSecretHash = (import ../authelia/options.nix lib).derivableClientSecretHash cfg.oidc.clientSecretFile;
      userGroup = lib.mkOption {
        type = lib.types.str;
        default = "${name}_user";
        description = "Users of this group will be able to log in";
      };
    };
    db = {
      username = lib.mkOption {
        type = lib.types.str;
        default = name;
        description = "Database user name";
      };
      passwordFile = lib.mkOption {
        type = lib.types.path;
        description = "Path to the file containing the database password";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nps.stacks.lldap.bootstrap.groups = lib.mkIf cfg.oidc.enable {
      ${cfg.oidc.userGroup} = {};
    };

    nps.stacks.authelia = lib.mkIf cfg.oidc.enable {
      oidc.clients.${name} = {
        client_name = displayName;
        client_secret = cfg.oidc.clientSecretHash;
        public = false;
        authorization_policy = name;
        require_pkce = false;
        pkce_challenge_method = "";
        pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
        redirect_uris = [
          "${publicUrl}/api/auth/oidc/callback"
        ];
        token_endpoint_auth_method = "client_secret_post";
      };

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
        image = "docker.io/penpotapp/frontend:2.20.0";
        volumeMap.assets = "${storage}/assets:/opt/data/assets";
        environment =
          {
            PENPOT_FLAGS = flags;
            PENPOT_PUBLIC_URI = publicUrl;
            PENPOT_BACKEND_URI = "http://${backendName}:6060";
            PENPOT_EXPORTER_URI = "http://${exporterName}:6061";
            PENPOT_ADMIN_CONSOLE_URI = adminConsoleUrl;
          }
          // lib.optionalAttrs cfg.enableMcp {
            PENPOT_MCP_URI = "http://${mcpName}:4401";
            PENPOT_MCP_URI_WS = "http://${mcpName}:4402";
          }
          // lib.optionalAttrs cfg.oidc.enable {
            PENPOT_OIDC_NAME = "Authelia";
          };
        extraConfig.Container.UserNS = userNS;

        # Nginx resolves the admin console on startup and fails if it is not available
        dependsOnContainer = [backendName adminConsoleName];
        wantsContainer = [exporterName] ++ lib.optional cfg.enableMcp mcpName;
        stack = name;
        port = 8080;
        traefik.name = name;
        dashboard = {
          inherit category description;
          name = displayName;
          icon = "di:penpot";
        };
      };

      ${backendName} = {
        image = "docker.io/penpotapp/backend:2.20.0";
        volumeMap.assets = "${storage}/assets:/opt/data/assets";

        # Join Traefik network for internal communication required for OIDC
        network = lib.optional cfg.oidc.enable config.nps.stacks.traefik.network.name;
        extraEnv =
          {
            PENPOT_FLAGS = flags;
            PENPOT_PUBLIC_URI = publicUrl;
            PENPOT_SECRET_KEY.fromFile = cfg.secretKeyFile;
            PENPOT_ADMIN_CONSOLE_URI = adminConsoleUrl;
            PENPOT_REDIS_URI = redisUrl;
            PENPOT_OBJECTS_STORAGE_BACKEND = "fs";
            PENPOT_OBJECTS_STORAGE_FS_DIRECTORY = "/opt/data/assets";
          }
          // dbEnv
          // lib.optionalAttrs cfg.oidc.enable (let
            authelia = config.nps.containers.authelia.traefik;
          in {
            PENPOT_OIDC_CLIENT_ID = name;
            PENPOT_OIDC_CLIENT_SECRET.fromFile = cfg.oidc.clientSecretFile;
            PENPOT_OIDC_BASE_URI = "${authelia.serviceUrl}/";
            # Discovery only runs once on startup, OIDC would stay disabled if Authelia isn't ready by then
            PENPOT_OIDC_AUTH_URI = "${authelia.serviceUrl}/api/oidc/authorization";
            PENPOT_OIDC_TOKEN_URI = "${authelia.serviceUrl}/api/oidc/token";
            PENPOT_OIDC_USER_URI = "${authelia.serviceUrl}/api/oidc/userinfo";
            PENPOT_OIDC_SCOPES = "openid profile email";
            PENPOT_OIDC_USER_INFO_SOURCE = "userinfo";
            # Authelia resolves to a private address, which is blocked by default
            PENPOT_SSRF_ALLOWED_HOSTS = authelia.serviceHost;
          })
          // cfg.extraEnv;
        extraConfig.Container.UserNS = userNS;

        dependsOnContainer = [dbName valkeyName];
        wantsContainer = lib.optional cfg.oidc.enable "authelia";
        stack = name;
        dashboard = {
          inherit category;
          name = "Backend";
          icon = "di:penpot";
          parent = name;
        };
      };

      ${exporterName} = {
        image = "docker.io/penpotapp/exporter:2.20.0";
        extraEnv = {
          PENPOT_FLAGS = flags;
          PENPOT_PUBLIC_URI = publicUrl;
          PENPOT_INTERNAL_URI = internalUrl;
          PENPOT_SECRET_KEY.fromFile = cfg.secretKeyFile;
          PENPOT_REDIS_URI = redisUrl;
        };

        dependsOnContainer = [valkeyName];
        stack = name;
        dashboard = {
          inherit category;
          name = "Exporter";
          icon = "di:penpot";
          parent = name;
        };
      };

      ${adminConsoleName} = {
        image = "docker.io/penpotapp/admin-console:2.20.0";
        extraEnv =
          {
            PENPOT_PUBLIC_URI = publicUrl;
            PENPOT_INTERNAL_URI = internalUrl;
            PENPOT_SECRET_KEY.fromFile = cfg.secretKeyFile;
          }
          // dbEnv;

        dependsOnContainer = [dbName];
        stack = name;
        dashboard = {
          inherit category;
          name = "Admin Console";
          icon = "di:penpot";
          parent = name;
        };
      };

      ${mcpName} = lib.mkIf cfg.enableMcp {
        image = "docker.io/penpotapp/mcp:2.20.0";
        stack = name;
        dashboard = {
          inherit category;
          name = "MCP";
          icon = "di:penpot";
          parent = name;
        };
      };

      ${valkeyName} = {
        image = "docker.io/valkey/valkey:8.1";
        environment.VALKEY_EXTRA_FLAGS = "--maxmemory 128mb --maxmemory-policy volatile-lfu";

        extraConfig.Container = {
          Notify = "healthy";
          HealthCmd = "valkey-cli ping";
          HealthInterval = "10s";
          HealthTimeout = "10s";
          HealthRetries = 5;
          HealthStartPeriod = "10s";
          HealthOnFailure = "kill";
        };

        stack = name;
        dashboard = {
          inherit category;
          name = "Valkey";
          icon = "di:valkey";
          parent = name;
        };
      };

      ${dbName} = {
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
