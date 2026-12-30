{
  config,
  lib,
  pkgs,
  ...
}: let
  stackName = "streaming";

  jellyfinName = "jellyfin";
  sonarrName = "sonarr";
  radarrName = "radarr";
  bazarrName = "bazarr";
  arrNames = [sonarrName radarrName bazarrName];
  seerrName = "seerr";
  profilarrName = "profilarr";
  profilarrParserName = "${profilarrName}-parser";
  maintainerrName = "maintainerr";
  cleanarrName = "cleanarr";

  category = "Media & Downloads";
  jellyfinDescription = "Media Server";
  jellyfinDisplayName = "Jellyfin";
  sonarrDescription = "Series Management";
  sonarrDisplayName = "Sonarr";
  radarrDescription = "Movie Management";
  radarrDisplayName = "Radarr";
  bazarrDescription = "Subtitle Management";
  bazarrDisplayName = "Bazarr";
  seerrDescription = "Media Requests";
  seerrDisplayName = "Seerr";
  profilarrDisplayName = "Profilarr";
  profilarrDescription = "Configuration Management";

  maintainerrDisplayName = "Maintainerr";
  maintainerrDescription = "Library Maintenance";
  cleanarrDisplayName = "Cleanarr";
  cleanarrDescription = "Unused Media Cleanup";

  cfg = config.nps.stacks.${stackName};
  storage = "${config.nps.storageBaseDir}/${stackName}";
  mediaStorage = "${config.nps.mediaStorageBaseDir}";

  arrlib = import ../arrlib.nix {
    inherit
      config
      lib
      pkgs
      stackName
      storage
      mediaStorage
      category
      ;
  };

  json = pkgs.formats.json {};

  # Reuse the API key of an *arr service, if it is already set through `extraEnv`
  arrApiKeyFile = name: cfg.${name}.extraEnv."${lib.toUpper name}__AUTH__APIKEY".fromFile or null;

  mkApiKeyOption = service: default:
    lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      inherit default;
      description = ''
        File containing the ${service} API key. If set, the connection to ${service} is configured in Cleanarr.
      '';
    };

  # Cleanarr connections which can be generated, as `secret` file + the rest of the instance
  cleanarrConnections = let
    arrConnection = name: displayName: port:
      lib.optional (cfg.${name}.enable && cfg.cleanarr.${name}.apiKeyFile != null) {
        key = name;
        secretFile = cfg.cleanarr.${name}.apiKeyFile;
        secretAttr = "apiKey";
        instance = {
          id = name;
          name = displayName;
          url = "http://${name}:${toString port}";
          enabled = true;
        };
      };
  in
    arrConnection sonarrName sonarrDisplayName 8989
    ++ arrConnection radarrName radarrDisplayName 7878
    ++ lib.optional (cfg.jellyfin.enable && cfg.cleanarr.jellyfin.apiKeyFile != null) {
      key = jellyfinName;
      secretFile = cfg.cleanarr.jellyfin.apiKeyFile;
      secretAttr = "apiKey";
      instance = {
        id = jellyfinName;
        name = jellyfinDisplayName;
        url = "http://${jellyfinName}:8096";
        enabled = true;
      };
    }
    ++ lib.optional (cfg.useQbittorrent && cfg.cleanarr.qbittorrent.passwordFile != null) {
      key = "qbittorrent";
      secretFile = cfg.cleanarr.qbittorrent.passwordFile;
      secretAttr = "password";
      instance = {
        id = "qbittorrent";
        name = "qBittorrent";
        # Behind the VPN, qBittorrent is only reachable through the Gluetun container
        url = "http://${
          if config.nps.stacks.qbittorrent.gluetun.enable
          then "gluetun"
          else "qbittorrent"
        }:8080";
        inherit (cfg.cleanarr.qbittorrent) username categories;
        enabled = true;
      };
    };

  # Merges the declared settings into config.json. Cleanarr replaces the file when saving from the UI
  # (rename), so it has to be a regular file in the config directory instead of a single file mount.
  cleanarrConfigScript = pkgs.writeShellApplication {
    name = "cleanarr-config";
    runtimeInputs = [pkgs.coreutils pkgs.jq];
    text = ''
      umask 077
      dir=${lib.escapeShellArg "${storage}/${cleanarrName}"}
      file="$dir/config.json"
      mkdir -p "$dir"
      [ -s "$file" ] || echo '{}' > "$file"

      declared='{}'
      ${lib.concatMapStringsSep "\n" (c: ''
          declared=$(jq \
            --rawfile secret ${lib.escapeShellArg (toString c.secretFile)} \
            --argjson instance ${lib.escapeShellArg (builtins.toJSON c.instance)} \
            '.${c.key} = [$instance + {${c.secretAttr}: ($secret | rtrimstr("\n"))}]' <<< "$declared")
        '')
        cleanarrConnections}
      # Declared top level keys win, everything else set in the UI is kept
      jq -s '.[0] + .[1] + .[2]' "$file" - ${json.generate "cleanarr-settings.json" cfg.cleanarr.settings} <<< "$declared" > "$file.tmp"
      mv "$file.tmp" "$file"
    '';
  };
in {
  imports = import ../mkAliases.nix config lib stackName [
    jellyfinName
    (arrlib.arrContainerNames arrNames)
    seerrName
    profilarrName
    profilarrParserName
    maintainerrName
    cleanarrName
  ];

  options.nps.stacks.${stackName} =
    {
      enable = lib.mkEnableOption stackName;
      useQbittorrent = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether to enable the qBittorrent stack and connect it to the streaming network.
          The qBittorrent stack (Gluetun, qBittorrent and qui) runs standalone and is attached to the streaming network and Traefik.
        '';
      };
      useProwlarr = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether to enable the Prowlarr stack and connect it to the streaming network.
          The Prowlarr stack runs standalone and is attached to the streaming network and Traefik.
        '';
      };
      useSabnzbd = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable the SABnzbd stack and connect it to the streaming network.
          The SABnzbd stack runs standalone and is attached to the streaming network and Traefik.
        '';
      };
      ${jellyfinName} = {
        enable =
          lib.mkEnableOption "Jellyfin"
          // {
            default = true;
          };
        oidc = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether to enable OIDC login with Authelia. This will register an OIDC client in Authelia
              and setup the necessary configuration file.

              The plugin configuration will be automatically provided, the plugin itself has to be installed in the
              Jellyfin Web-UI tho.

              For details, see:

              - <https://www.authelia.com/integration/openid-connect/clients/jellyfin/>
              - <https://github.com/9p4/jellyfin-plugin-sso>
            '';
          };
          clientSecretFile = (import ../authelia/options.nix lib).clientSecretFile;
          clientSecretHash = (import ../authelia/options.nix lib).derivableClientSecretHash cfg.jellyfin.oidc.clientSecretFile;
          adminGroup = lib.mkOption {
            type = lib.types.str;
            default = "${jellyfinName}_admin";
            description = "Users of this group will be assigned admin rights in Jellyfin";
          };
          userGroup = lib.mkOption {
            type = lib.types.str;
            default = "${jellyfinName}_user";
            description = "Users of this group will be able to log in";
          };
        };
      };
      ${profilarrName} = {
        enable = lib.mkEnableOption "Profilarr";
        enableParser = lib.mkEnableOption "Profilarr Parser";
        oidc = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether to enable OIDC login with Authelia. This will register an OIDC client in Authelia
              and setup the necessary configuration.

              For details, see:

              - <https://v2.dictionarry.dev/profilarr-setup/installation?section=authentication>
            '';
          };
          clientSecretFile = (import ../authelia/options.nix lib).clientSecretFile;
          clientSecretHash = (import ../authelia/options.nix lib).derivableClientSecretHash cfg.profilarr.oidc.clientSecretFile;
          userGroup = lib.mkOption {
            type = lib.types.str;
            default = "${profilarrName}_user";
            description = "Users of this group will be able to log in";
          };
        };
      };
      ${seerrName}.enable = lib.mkEnableOption "Seerr";
      ${maintainerrName}.enable = lib.mkEnableOption "Maintainerr";
      ${cleanarrName} = {
        enable = lib.mkEnableOption "Cleanarr";
        sonarr.apiKeyFile = mkApiKeyOption sonarrDisplayName (arrApiKeyFile sonarrName);
        radarr.apiKeyFile = mkApiKeyOption radarrDisplayName (arrApiKeyFile radarrName);
        jellyfin.apiKeyFile = mkApiKeyOption jellyfinDisplayName null;
        qbittorrent = {
          username = lib.mkOption {
            type = lib.types.str;
            default = "admin";
            description = "Username of the qBittorrent Web UI.";
          };
          passwordFile = lib.mkOption {
            type = lib.types.nullOr lib.types.path;
            default = null;
            description = ''
              File containing the qBittorrent Web UI password. If set, the connection to qBittorrent is configured in Cleanarr.
            '';
          };
          categories = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = ["radarr" "tv-sonarr"];
            description = ''
              qBittorrent categories Cleanarr is allowed to touch. An empty list means all categories.
              Only used if `passwordFile` is set.
            '';
          };
        };
        settings = lib.mkOption {
          type = json.type;
          default = {};
          example = {
            downloadPaths = ["/media/torrents"];
            minAgeHours = 48;
          };
          description = ''
            Settings merged into Cleanarr's `config.json` on every start.
            Top level keys declared here (or generated from the connection options) replace changes made in the UI,
            all other settings are kept. The media directory is mounted at `/media`.

            See <https://github.com/gapidobri/cleanarr/blob/master/internal/config/config.go>
          '';
        };
      };
    }
    // lib.genAttrs arrNames (
      name:
        arrlib.mkArrOptions name
        // lib.optionalAttrs (name == radarrName) {
          oidc = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = ''
                Whether to enable OIDC login with Authelia. This will register an OIDC client in Authelia
                and setup the necessary configuration.
              '';
            };
            clientSecretFile = (import ../authelia/options.nix lib).clientSecretFile;
            clientSecretHash = (import ../authelia/options.nix lib).derivableClientSecretHash cfg.radarr.oidc.clientSecretFile;
            userEmail = lib.mkOption {
              type = lib.types.str;
              description = ''
                Email address of the single user allowed to log in to Radarr via OIDC.
              '';
            };
          };
        }
    );

  config = lib.mkIf cfg.enable {
    # Enable qBittorrent stack. Attach Gluetun to the streaming network when the VPN is enabled, otherwise qBittorrent directly
    nps.stacks.qbittorrent.enable = lib.mkIf cfg.useQbittorrent true;
    # Enable Prowlarr stack & connect it to the streaming stack network
    nps.stacks.prowlarr.enable = lib.mkIf cfg.useProwlarr true;
    # Enable SABnzbd stack & connect it to the streaming stack network
    nps.stacks.sabnzbd.enable = lib.mkIf cfg.useSabnzbd true;
    nps.containers = lib.mkMerge [
      (lib.mkIf cfg.useQbittorrent {
        ${
          if config.nps.stacks.qbittorrent.gluetun.enable
          then "gluetun"
          else "qbittorrent"
        }.network = [stackName];
      })
      (lib.mkIf cfg.useProwlarr {
        prowlarr.network = [stackName];
      })
      (lib.mkIf cfg.useSabnzbd {
        sabnzbd.network = [stackName];
      })
    ];

    nps.stacks.lldap.bootstrap.groups = lib.mkMerge [
      (lib.mkIf (cfg.jellyfin.enable && cfg.jellyfin.oidc.enable) {
        ${cfg.jellyfin.oidc.adminGroup} = {};
        ${cfg.jellyfin.oidc.userGroup} = {};
      })
      (lib.mkIf (cfg.profilarr.enable && cfg.profilarr.oidc.enable) {
        ${cfg.profilarr.oidc.userGroup} = {};
      })
    ];
    nps.stacks.authelia = lib.mkMerge [
      (lib.mkIf (cfg.jellyfin.enable && cfg.jellyfin.oidc.enable) {
        oidc.clients.${jellyfinName} = {
          client_name = "Jellyfin";
          client_secret = cfg.jellyfin.oidc.clientSecretHash;
          public = false;
          authorization_policy = config.nps.stacks.authelia.defaultAllowPolicy;
          require_pkce = true;
          pkce_challenge_method = "S256";
          pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
          token_endpoint_auth_method = "client_secret_post";
          redirect_uris = [
            "${cfg.containers.${jellyfinName}.traefik.serviceUrl}/sso/OID/redirect/authelia"
          ];
        };
      })
      (lib.mkIf (cfg.profilarr.enable && cfg.profilarr.oidc.enable) {
        oidc.clients.${profilarrName} = {
          client_name = profilarrDisplayName;
          client_secret = cfg.profilarr.oidc.clientSecretHash;
          public = false;
          authorization_policy = profilarrName;
          require_pkce = false;
          pkce_challenge_method = "";
          pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
          token_endpoint_auth_method = "client_secret_post";
          redirect_uris = [
            "${cfg.containers.${profilarrName}.traefik.serviceUrl}/auth/oidc/callback"
          ];
        };
        # No real RBAC control based on custom claims / groups yet. Restrict user-access on Authelia level
        settings.identity_providers.oidc.authorization_policies.${profilarrName} = {
          default_policy = "deny";
          rules = [
            {
              policy = config.nps.stacks.authelia.defaultAllowPolicy;
              subject = "group:${cfg.profilarr.oidc.userGroup}";
            }
          ];
        };
      })
      (lib.mkIf (cfg.radarr.enable && cfg.radarr.oidc.enable) {
        oidc.clients.${radarrName} = {
          client_name = radarrDisplayName;
          client_secret = cfg.radarr.oidc.clientSecretHash;
          public = false;
          authorization_policy = config.nps.stacks.authelia.defaultAllowPolicy;
          require_pkce = true;
          pkce_challenge_method = "S256";
          pre_configured_consent_duration = config.nps.stacks.authelia.oidc.defaultConsentDuration;
          token_endpoint_auth_method = "client_secret_post";
          redirect_uris = [
            "${cfg.containers.${radarrName}.traefik.serviceUrl}/signin-oidc"
          ];
        };
      })
    ];

    services.podman.containers =
      {
        ${jellyfinName} = let
          brandingXml = pkgs.writeText "branding.xml" ''
            <?xml version="1.0" encoding="utf-8"?>
            <BrandingOptions xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
              <LoginDisclaimer>&lt;form action="${config.nps.containers.jellyfin.traefik.serviceUrl}/sso/OID/start/authelia"&gt;
              &lt;button class="raised block emby-button button-submit"&gt;
                Sign in with Authelia
              &lt;/button&gt;
            &lt;/form&gt;</LoginDisclaimer>
              <CustomCss>a.raised.emby-button {
              padding: 0.9em 1em;
              color: inherit !important;
            }
            .disclaimerContainer {
              display: block;
            }</CustomCss>
              <SplashscreenEnabled>true</SplashscreenEnabled>
            </BrandingOptions>
          '';
        in
          lib.mkIf cfg.jellyfin.enable {
            # renovate: versioning=regex:^version-(?<major>\d+)\.(?<minor>\d+)(?:\.(?<patch>\d+))?(?<compatibility>ubu\d+)$
            image = "lscr.io/linuxserver/jellyfin:version-12.4ubu2604";
            volumeMap = {
              config = "${storage}/${jellyfinName}:/config";
              media = "${mediaStorage}:/media";
              brandingXml = lib.mkIf (cfg.jellyfin.oidc.enable) "${brandingXml}:/config/branding.xml";
            };

            templateMount = lib.optional cfg.jellyfin.oidc.enable {
              templatePath = pkgs.writeText "oidc-template" (
                import ./jellyfin_sso_config.nix {
                  autheliaUri = config.nps.containers.authelia.traefik.serviceUrl;
                  clientId = jellyfinName;
                  adminGroup = cfg.jellyfin.oidc.adminGroup;
                  userGroup = cfg.jellyfin.oidc.userGroup;
                  clientSecretFile = cfg.jellyfin.oidc.clientSecretFile;
                }
              );
              destPath = "/config/data/plugins/configurations/SSO-Auth.xml";
            };

            devices = ["/dev/dri:/dev/dri"];
            environment = {
              PUID = config.nps.defaultUid;
              PGID = config.nps.defaultGid;
              JELLYFIN_PublishedServerUrl =
                config.services.podman.containers.${jellyfinName}.traefik.serviceUrl;
            };

            wantsContainer = lib.optional cfg.jellyfin.oidc.enable "authelia";
            port = 8096;
            stack = stackName;
            traefik.name = jellyfinName;
            dashboard = {
              inherit category;
              name = jellyfinDisplayName;
              description = jellyfinDescription;
              icon = "di:jellyfin";
            };
            homepage.settings.widget.type = "jellyfin";
          };

        ${seerrName} = lib.mkIf cfg.seerr.enable {
          image = "ghcr.io/seerr-team/seerr:v3.5.2";
          user = "${toString config.nps.defaultUid}:${toString config.nps.defaultGid}";
          volumeMap.config = "${storage}/${seerrName}/config:/app/config";
          environment.PORT = 5055;

          port = 5055;
          traefik.name = seerrName;
          stack = stackName;
          dashboard = {
            inherit category;
            name = seerrDisplayName;
            description = seerrDescription;
            icon = "di:overseerr";
          };
        };

        ${maintainerrName} = lib.mkIf cfg.maintainerr.enable {
          image = "ghcr.io/maintainerr/maintainerr:3.36.0";
          user = "${toString config.nps.defaultUid}:${toString config.nps.defaultGid}";
          volumeMap = {
            data = "${storage}/${maintainerrName}/data:/opt/data";
            media = "${mediaStorage}:/media";
          };

          port = 6246;
          traefik.name = maintainerrName;
          stack = stackName;
          dashboard = {
            inherit category;
            name = maintainerrDisplayName;
            description = maintainerrDescription;
            icon = "di:maintainerr";
          };
        };

        ${cleanarrName} = lib.mkIf cfg.cleanarr.enable {
          image = "ghcr.io/gapidobri/cleanarr:sha-641dd3d";
          user = "${toString config.nps.defaultUid}:${toString config.nps.defaultGid}";
          volumeMap = {
            config = "${storage}/${cleanarrName}:/config";
            # Has to match the paths of Sonarr, Radarr and the download clients
            media = "${mediaStorage}:/media";
          };

          extraConfig.Service.ExecStartPre =
            lib.optional (cleanarrConnections != [] || cfg.cleanarr.settings != {})
            (lib.getExe cleanarrConfigScript);

          wantsContainer =
            lib.optional cfg.sonarr.enable sonarrName
            ++ lib.optional cfg.radarr.enable radarrName;

          port = 9797;
          traefik.name = cleanarrName;
          stack = stackName;
          dashboard = {
            inherit category;
            name = cleanarrDisplayName;
            description = cleanarrDescription;
            icon = "mdi:broom";
          };
        };

        ${profilarrName} = lib.mkIf cfg.profilarr.enable {
          image = "ghcr.io/dictionarry-hub/profilarr:2.3.1";
          volumeMap.config = "${storage}/${profilarrName}/config:/config";

          extraEnv =
            {
              PUID = config.nps.defaultUid;
              PGID = config.nps.defaultGid;
              ORIGIN = cfg.containers.${profilarrName}.traefik.serviceUrl;
            }
            // lib.optionalAttrs cfg.profilarr.enableParser {
              PARSER_HOST = profilarrParserName;
              PARSER_PORT = 5000;
            }
            // lib.optionalAttrs cfg.profilarr.oidc.enable {
              AUTH = "oidc";
              OIDC_DISCOVERY_URL = "${config.nps.containers.authelia.traefik.serviceUrl}/.well-known/openid-configuration";
              OIDC_CLIENT_ID = profilarrName;
              OIDC_CLIENT_SECRET.fromFile = cfg.profilarr.oidc.clientSecretFile;
            };

          wantsContainer = lib.optional cfg.profilarr.enableParser profilarrParserName ++ lib.optional cfg.profilarr.oidc.enable "authelia";

          port = 6868;
          traefik.name = profilarrName;
          stack = stackName;
          dashboard = {
            inherit category;
            name = profilarrDisplayName;
            description = profilarrDescription;
            icon = "di:profilarr";
          };
        };

        ${profilarrParserName} = lib.mkIf cfg.profilarr.enableParser {
          image = "ghcr.io/dictionarry-hub/profilarr-parser:2.3.1";
          stack = stackName;
          dashboard = {
            inherit category;
            name = "Profilarr Parser";
            icon = "di:profilarr";
            parent = profilarrName;
          };
        };

        ${sonarrName} = lib.mkIf cfg.sonarr.enable (arrlib.mkArrBase sonarrName
          // {
            image = "lscr.io/linuxserver/sonarr:4.0.20";
            port = 8989;

            dashboard = {
              inherit category;
              name = sonarrDisplayName;
              description = sonarrDescription;
              icon = "di:sonarr";
            };
            homepage.settings.widget.type = "sonarr";
          });

        ${radarrName} = let
          base = arrlib.mkArrBase radarrName;
        in
          lib.mkMerge [
            (lib.mkIf cfg.radarr.enable (base
              // {
                image = "lscr.io/linuxserver/radarr:7.1.2";
                port = 7878;
                wantsContainer = base.wantsContainer ++ lib.optional cfg.radarr.oidc.enable "authelia";

                dashboard = {
                  inherit category;
                  name = radarrDisplayName;
                  description = radarrDescription;
                  icon = "di:radarr";
                };
                homepage.settings.widget.type = "radarr";
              }))
            (lib.mkIf (cfg.radarr.enable && cfg.radarr.oidc.enable) {
              extraEnv = {
                RADARR__AUTH__METHOD = "Oidc";
                RADARR__AUTH__REQUIRED = "Enabled";
                RADARR__AUTH__OIDCAUTHORITY = config.nps.containers.authelia.traefik.serviceUrl;
                RADARR__AUTH__OIDCCLIENTID = radarrName;
                RADARR__AUTH__OIDCCLIENTSECRET.fromFile = cfg.radarr.oidc.clientSecretFile;
                RADARR__AUTH__OIDCUSERIDENTIFIER = cfg.radarr.oidc.userEmail;
                RADARR__AUTH__OIDCSCOPES = "openid profile email";
                RADARR__SERVER__TRUSTEDNETWORKS = config.nps.stacks.traefik.network.subnet;
              };
            })
          ];

        ${bazarrName} = lib.mkIf cfg.bazarr.enable (arrlib.mkArrBase bazarrName
          // {
            image = "lscr.io/linuxserver/bazarr:1.6.3";
            port = 6767;

            dashboard = {
              inherit category;
              name = bazarrDisplayName;
              description = bazarrDescription;
              icon = "di:bazarr";
            };
            homepage.settings.widget.type = "bazarr";
          });
      }
      // arrlib.arrDbs arrNames;
  };
}
