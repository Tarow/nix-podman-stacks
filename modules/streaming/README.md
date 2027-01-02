Full streaming and automation stack containing:

- Sonarr: TV series PVR (automated episode downloads)
  - [Github](https://github.com/Sonarr/Sonarr)
  - [Website](https://sonarr.tv)
- Radarr: Movie manager/automator
  - [Github](https://github.com/Radarr/Radarr)
  - [Website](https://radarr.video)
- Bazarr: Subtitle downloader for Sonarr/Radarr
  - [Github](https://github.com/morpheus65535/bazarr)
  - [Website](https://www.bazarr.media)
- Seerr: Media request/management UI
  - [Github](https://github.com/seerr-team/seerr)
  - [Website](https://seerr.dev)
- Profilarr: Configuration Management Platform for Radarr/Sonarr
  - [Github](https://github.com/Dictionarry-Hub/profilarr)
  - [Website](https://dictionarry.dev/)
- Maintainerr: Library maintenance tool for Plex, Jellyfin and Emby
  - [Github](https://github.com/maintainerr/maintainerr)
  - [Website](https://maintainerr.info)
- Cleanarr: Finds and deletes media that Sonarr/Radarr no longer use
  - [Github](https://github.com/gapidobri/cleanarr)

By default, the following services are enabled:

- Sonarr
- Radarr
- Bazarr

Additionally, the following services can be enabled (disabled by default):

- Seerr
- Profilarr
- Maintainerr
- Cleanarr

> [!NOTE]
> The following services are provided by separate stacks:
>
> - [qBittorrent (with Gluetun and qui)](https://tarow.github.io/nix-podman-stacks/docs/stacks/qbittorrent.html) — enabled by default via `nps.stacks.streaming.useQbittorrent = true`
> - [Prowlarr](https://tarow.github.io/nix-podman-stacks/docs/stacks/prowlarr.html) — enabled by default via `nps.stacks.streaming.useProwlarr = true`
> - [SABnzbd](https://tarow.github.io/nix-podman-stacks/docs/stacks/sabnzbd.html) — disabled by default, enable with `nps.stacks.streaming.useSabnzbd = true`

## Examples

### Base

```nix
{
  nps.stacks.streaming = {
    enable = true;
  };
}
```

### Full

```nix
{config, ...}: {
  nps.stacks.streaming = {
    enable = true;

    jellyfin = {
      oidc = {
        enable = true;
        clientSecretFile = config.sops.secrets."jellyfin/authelia/client_secret".path;
      };
    };

    radarr.oidc = {
      enable = true;
      clientSecretFile = config.sops.secrets."radarr/authelia/client_secret".path;
      userEmail = "admin@example.com";
    };

    profilarr.enable = true;
    seerr.enable = true;
    maintainerr.enable = true;
  };
}
```

### Cleanarr

Cleanarr has no authentication of its own and can delete media, so protect it with Authelia.

```nix
{config, ...}: {
  nps.stacks.streaming = {
    enable = true;

    cleanarr = {
      enable = true;
      # Sonarr/Radarr keys are picked up automatically if set through `extraEnv.<NAME>__AUTH__APIKEY.fromFile`
      sonarr.apiKeyFile = config.sops.secrets."sonarr/api_key".path;
      radarr.apiKeyFile = config.sops.secrets."radarr/api_key".path;
      jellyfin.apiKeyFile = config.sops.secrets."jellyfin/api_key".path;
      qbittorrent.passwordFile = config.sops.secrets."qbittorrent/password".path;
      settings.downloadPaths = ["/media/torrents"];
    };
  };

  # Requires the Authelia stack
  nps.containers.cleanarr.forwardAuth = {
    enable = true;
    rules = [
      {
        policy = "one_factor";
        subject = "group:cleanarr_user";
      }
    ];
  };
  nps.stacks.lldap.bootstrap.groups.cleanarr_user = {};
}
```

Set `settings.downloadPaths` to where your download client saves files, otherwise hardlinks and
leftovers in that folder are not found.

## Notes

By default, Jellyfin writes to `/config/cache/transcodes` for transcoding. This can cause a high amount of write operations on the underlying disk.
To avoid this, you can optionally mount a tmpfs into the container:

```nix
{
  nps.stacks.streaming = {
    containers.jellyfin.extraPodmanArgs = [ "--tmpfs=/config/cache/transcodes:size=4G" ];
  };
}
```

Ram size to be determined on what you have available but 4G seems to be sufficient for most transcodes.
Thanks to [@Zer0PointModule](https://github.com/Zer0PointModule) for the hint.
