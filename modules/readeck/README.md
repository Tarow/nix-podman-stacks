Simple web application to save the readable content of web pages you like and want to keep forever

- [Codeberg](https://codeberg.org/readeck/readeck)
- [Website](https://readeck.org/)

## Example

```nix
{config, ...}: {
  nps.stacks.readeck = {
    enable = true;
    secretKeyFile = config.sops.secrets."readeck/secret_key".path;

    db = {
      type = "postgres";
      passwordFile = config.sops.secrets."readeck/db_password".path;
    };
    oidc = {
      enable = true;
      clientSecretFile = config.sops.secrets."readeck/authelia/client_secret".path;
      clientSecretHash = "$pbkdf2-sha512$...";
    };
  };
}
```
