{dummySecretFile, ...}: {
  imports = [./default.nix];
  nps.stacks.windshift.db = {
    type = "postgres";
    passwordFile = dummySecretFile;
  };
}
