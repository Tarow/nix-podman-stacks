{dummySecretFile, ...}: {
  nps.stacks.windshift = {
    enable = true;
    secretKeyFile = dummySecretFile;
  };
}
