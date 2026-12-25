{dummySecretFile, ...}: {
  nps.stacks.readeck = {
    enable = true;
    secretKeyFile = dummySecretFile;
  };
}
