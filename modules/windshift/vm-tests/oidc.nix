{dummyClientSecretHash, ...}: {
  imports = [
    ./default.nix
    ../../authelia/vm-tests/default.nix
  ];
  nps.stacks.windshift.oidc = {
    registerClient = true;
    clientSecretHash = dummyClientSecretHash;
  };
}
