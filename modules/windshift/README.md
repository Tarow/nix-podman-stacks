Self-hosted work management platform and Jira alternative

- [Github](https://github.com/Windshiftapp/windshift)
- [Website](https://windshift.sh/)

## Example

```nix
{config, ...}: {
  nps.stacks.windshift = {
    enable = true;
    secretKeyFile = config.sops.secrets."windshift/secret_key".path;

    db = {
      type = "postgres";
      passwordFile = config.sops.secrets."windshift/db_password".path;
    };
    oidc = {
      registerClient = true;
      clientSecretHash = "$pbkdf2-sha512$...";
    };
  };
}
```

## OIDC

SSO providers can only be configured in the Windshift UI. Add an OIDC provider with the following settings:

- **Slug**: `authelia` (has to match the `oidc.providerSlug` option)
- **Issuer URL**: URL of your Authelia instance
- **Client ID**: `windshift`
- **Client Secret**: the plaintext client secret
- **Scopes**: `openid email profile`

Enable automatic user provisioning in the provider settings to create users on first login.
