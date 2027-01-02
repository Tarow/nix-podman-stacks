{dummySecretFile, ...}: {
  imports = [./default.nix];
  nps.stacks.streaming.cleanarr = {
    enable = true;
    sonarr.apiKeyFile = dummySecretFile;
    radarr.apiKeyFile = dummySecretFile;
    jellyfin.apiKeyFile = dummySecretFile;
    settings.downloadPaths = ["/media/torrents"];
  };
}
