{
  config,
  lib,
  ...
}: let
  name = "pangolin-newt";
  cfg = config.nps.stacks.${name};
  sections = config.nps.stacks.socket-proxy.sections;

  category = "Network & Administration";
  displayName = "Pangolin Newt";
  description = "A tunneling client for Pangolin";
in {
  imports =
    [
      (import ../socket-proxy/mkSocketProxyOptionModule.nix {
        stack = name;
        permissions = {
          GET = [sections.containers];
        };
      })
    ]
    ++ import ../mkAliases.nix config lib name [name];

  options.nps.stacks.${name} = {
    enable = lib.mkEnableOption name;
    enableGrafanaDashboard = lib.mkEnableOption "Grafana Dashboard";
    enablePrometheusExport = lib.mkEnableOption "Prometheus Export";

    extraEnv = lib.mkOption {
      type = (import ../types.nix lib).extraEnv;
      default = {};
      description = ''
        Extra environment variables to set for the container.
        Variables can be either set directly or sourced from a file (e.g. for secrets).
      '';
      example = {
        PANGOLIN_ENDPOINT = {
          fromFile = "/run/secrets/secret_name";
        };
        NEWT_ID = {
          fromFile = "/run/secrets/secret_name";
        };
        NEWT_SECRET = {
          fromFile = "/run/secrets/secret_name";
        };
        NEWT_ADMIN_ADDR = ":2112";
        LOG_LEVEL = "INFO";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nps.stacks.monitoring.grafana = lib.mkIf cfg.enableGrafanaDashboard {
      dashboards = [./grafana_dashboard.json];
      settings.panels.disable_sanitize_html = true;
    };
    nps.stacks.monitoring.prometheus.settings = lib.mkIf cfg.enablePrometheusExport {
      scrape_configs = [
        {
          job_name = "pangolin-newt";
          honor_timestamps = true;
          metrics_path = "/metrics";
          scheme = "http";
          static_configs = [{targets = [(name + ":2112")];}];
        }
      ];
    };

    services.podman.containers.${name} = {
      image = "ghcr.io/fosrl/newt:1.23.0";
      extraEnv =
        {
          DOCKER_SOCKET = lib.mkIf (cfg.useSocketProxy) config.nps.stacks.socket-proxy.address;
        }
        // lib.optionalAttrs cfg.enablePrometheusExport {
          NEWT_METRICS_PROMETHEUS_ENABLED = true;
          # Defaults to 127.0.0.1:2112, which is not reachable from other containers
          NEWT_ADMIN_ADDR = ":2112";
        }
        // cfg.extraEnv;
      port = 2112;
      traefik.name = name;
      dashboard = {
        inherit category description;
        name = displayName;
        icon = "di:pangolin";
      };
    };
  };
}
