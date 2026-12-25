{dummySecretFile, ...}: {
  imports = [./default.nix];
  nps.stacks.readeck.db = {
    type = "postgres";
    passwordFile = dummySecretFile;
  };
}
