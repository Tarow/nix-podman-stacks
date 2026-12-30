Open-source design and prototyping platform

- [Github](https://github.com/penpot/penpot)
- [Website](https://penpot.app/)

## Example

```nix
{config, ...}: {
  nps.stacks.penpot = {
    enable = true;
    secretKeyFile = config.sops.secrets."penpot/secret_key".path;
    db.passwordFile = config.sops.secrets."penpot/db_password".path;

    oidc = {
      enable = true;
      clientSecretFile = config.sops.secrets."penpot/authelia/client_secret".path;
      clientSecretHash = "$pbkdf2-sha512$...";
    };

    # Optional, e.g. to send invitation emails
    flags = ["enable-smtp"];
    extraEnv = {
      PENPOT_SMTP_HOST = "smtp.example.com";
      PENPOT_SMTP_PORT = 587;
      PENPOT_SMTP_TLS = true;
      PENPOT_SMTP_USERNAME = "penpot";
      PENPOT_SMTP_PASSWORD.fromFile = config.sops.secrets."penpot/smtp_password".path;
    };
  };
}
```

## Registration

Without OIDC, anyone who can reach Penpot is able to register an account and email addresses are not verified.
To prevent this, add `disable-registration` to the `flags` option and create users from the command line:

```sh
podman exec -it penpot-backend python3 manage.py create-profile
```

When OIDC is enabled, public registration is disabled and users are created on their first login.
