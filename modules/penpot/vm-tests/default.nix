{dummySecretFile, ...}: {
  # The JVM backend and the headless browser of the exporter exceed the default 2 GiB
  npsTests.memorySize = 4096;
  nps.stacks.penpot = {
    enable = true;
    secretKeyFile = dummySecretFile;
    db.passwordFile = dummySecretFile;
  };
}
