# nix-inbuxa

Nix flake packaging the [inbuxa](https://git.coffeylabs.org/inbuxa/) mail
stack: the **server** (a Stalwart fork), the **webmail** client, the
**admin console** and the **CLI**, as four independent packages plus NixOS
service modules for the services.

Repo: <https://github.com/robertjakub/nix-inbuxa> — flake-ref
`github:robertjakub/nix-inbuxa`.

| Output | Upstream | Version |
| --- | --- | --- |
| `inbuxa-server` | [inbuxa-server](https://git.coffeylabs.org/inbuxa/inbuxa-server) | 27.1-rc.49 |
| `inbuxa-webmail` | [inbuxa-webmail](https://git.coffeylabs.org/inbuxa/inbuxa-webmail) | 27.1-rc.16 |
| `inbuxa-admin` | [inbuxa-admin](https://git.coffeylabs.org/inbuxa/inbuxa-admin) | 27.1-rc.24 |
| `inbuxa-cli` | [inbuxa-cli](https://git.coffeylabs.org/inbuxa/inbuxa-cli) | 27.1-rc.3 |

Platforms: `x86_64-linux`, `aarch64-linux`, `x86_64-darwin`, `aarch64-darwin`
(NixOS modules, obviously, only apply to Linux).

## Packages

From the flake root:

```console
nix build .#inbuxa-server   # mail server; binary: result/bin/inbuxa
nix build .#inbuxa-webmail  # webmail;       entrypoint: result/bin/inbuxa-webmail
nix build .#inbuxa-admin    # static admin console SPA in result/share/inbuxa-admin
nix build .#inbuxa-cli      # CLI admin tool (registries, settings apply)
```

or, from another flake:

```nix
{
  inputs.inbuxa.url = "github:robertjakub/nix-inbuxa";

  # e.g. in a dev shell or package:
  environment.systemPackages = [ inputs.inbuxa.packages.${pkgs.system}.inbuxa-server ];
}
```

or through the overlay, as plain `pkgs.inbuxa-*`:

```nix
{
  nixpkgs.overlays = [ inputs.inbuxa.overlays.default ];
  environment.systemPackages = [ pkgs.inbuxa-server ];
}
```

`inbuxa-server` is built with all store/transport features
(`sqlite postgres mysql rocks s3 redis azure nats zenoh kafka`, plus
`foundationdb` on Linux) against nixpkgs system libraries — no vendored C
builds. CLI one-shots are available straight from the package:

```console
result/bin/inbuxa --config=... --store-check quick
result/bin/inbuxa --config=... --upgrade-store
```

## NixOS modules

Import the modules from the flake and pick what you need. All three share the
same ergonomics: secrets via `credentials` (systemd `LoadCredential` + a
`<NAME>_FILE` env var), and — where it makes sense — a `webServer` knob
(`"caddy" | "nginx" | "none"`) for TLS at the edge.

`nixosModules.default` imports all three at once (each module stays inert
until its `enable = true`):

```nix
imports = [ inputs.inbuxa.nixosModules.default ];
```

### `services.inbuxa-server`

Minimal, first-boot bootstrap (the server serves its setup wizard on :8080
and writes the config into `/var/lib/inbuxa/config.toml`):

```nix
services.inbuxa-server = {
  enable = true;
  openFirewall = true;
};
```

Declarative config, fronted by Caddy for TLS on the HTTP/JMAP listener:

```nix
services.inbuxa-server = {
  enable = true;
  settings = {
    server.hostname = "mail.example.com";
    # storage, listeners, auth — full Stalwart TOML semantics
  };
  webServer = "caddy";          # fronts the HTTP listener with TLS; "nginx" or "none" (default)
  domain = "mail.example.com";
  openFirewall = true;          # opens firewallPorts: 25/465/587, 143/993, 110/995, 80/443/8080, 4190
  credentials.RECOVERY_ADMIN = config.sops.secrets."inbuxa/recovery-admin".path;
};
```

Config resolution: `configFile` (used as-is; keep it writable for the
bootstrap wizard) → `settings` (rendered to a read-only TOML in the store) →
`/var/lib/inbuxa/config.toml` (wizard-managed). When `webServer` is set, the
module trusts the proxy for `X-Forwarded-For`
(`INBUXA_MAIL_PROXY_TRUSTED_NETWORKS = 127.0.0.1`; override via
`environment`). Mail listeners keep their own TLS from the config — the
fronted `webServer` covers HTTP/JMAP/admin only.

`credentials` names are passed as `INBUXA_<NAME>_FILE`; known ones:
`RECOVERY_ADMIN`, `WEBMAIL_CLIENT_SECRET`, `RELAY_JOIN_TOKEN`, `RELAY_KEY`,
`EXPORT_S3_ACCESS_KEY`, `EXPORT_S3_SECRET_KEY`. `environment` passes plain
vars (`INBUXA_METRICS_PROMETHEUS_USERNAME`, ...).

Store-layout upgrades: `autoUpgrade` (default) runs the package's
`--upgrade-store` before start, so a pending step is applied and reported as
a visible start step of its own (the server boots the store itself either
way, and refuses to serve when migration fails). In a cluster, a
non-rolling-safe step waits for the other nodes under `--upgrade-store` and
refuses when they stay up — stop them first.

The server runs as a dedicated `inbuxa` user, and a root pre-start step
fixes wrong ownership and modes across `/var/lib/inbuxa` on every start —
metadata-only, only where they are wrong (a multi-GB store costs a walk,
never a copy). A store restored from a backup or left behind by an older
deployment heals itself instead of failing the server with an opaque store
error.

### `services.inbuxa-webmail`

The webmail is a node service; with `webServer` set it gets a TLS front.

```nix
services.inbuxa-webmail = {
  enable = true;
  mailServerUrl = "https://mail.example.com";
  webServer = "caddy";
  domain = "mail.example.org";  # PUBLIC_URL defaults to https://<domain>
  credentials = {
    APP_SECRET = config.sops.secrets."webmail/app-secret".path;      # REQUIRED (asserted)
    OAUTH_CLIENT_SECRET = config.sops.secrets."webmail/oauth".path;  # enables mail-server SSO
  };
};
```

- `APP_SECRET` is mandatory in production (asserted at rebuild; the server
  refuses to start without it) — `APP_SECRET_PREVIOUS` holds old secrets for
  zero-logout rotation.
- `publicUrl` / `adminUrl` default from the hosted `domain`s — of this module
  and of `services.inbuxa-admin` respectively; set them explicitly to
  override.
- `settings` passes extra env (`SESSION_BACKEND`, `SESSION_FILE`, `BASE_PATH`,
  `ADMIN_URL`, ...).

### `services.inbuxa-admin`

The admin console is a static SPA. The module bakes the deployment's
`api-base-url` and `oauth-client-id` into `index.html` at build time (a
one-second copy derivation — changing them never rebuilds the npm build).

```nix
services.inbuxa-admin = {
  enable = true;
  webServer = "caddy";
  domain = "admin.example.com";
  oauthClientId = "console";    # optional
};
```

With `apiBaseUrl = ""` (default) the browser stays same-origin and `/api/*`
is reverse-proxied to `proxyBackend` (default `http://127.0.0.1:8080`); set
`apiBaseUrl` to the mail server's URL for direct mode (needs server-side
CORS). `webServer = "none"` exposes `services.inbuxa-admin.servedRoot` — a
read-only derivation of the substituted SPA — for wiring into an external
server.

When admin, webmail and server are co-hosted, URLs wire themselves up:
the server auto-sets `INBUXA_ADMIN_URL` / `INBUXA_WEBMAIL_URL` and the
webmail auto-sets `ADMIN_URL` from each other's hosted domains.

## Secrets and hardening

Secrets never appear in unit files: `credentials` files are loaded through
systemd `LoadCredential` and referenced by `*_FILE` variables, which the
services natively support. sops-nix/agenix slots right in
(`credentials.X = config.sops.secrets.x.path;`); the units order themselves
after `sops-nix.service`.

Both service units run `DynamicUser` with a standard hardening set
(`ProtectSystem=strict`, kernel/syscall surface restrictions, `UMask=0077`).
The server retains only `CAP_NET_BIND_SERVICE` (for SMTP/IMAP on privileged
ports); the webmail drops all capabilities. `SystemCallFilter` is
deliberately not set — add it per-site after testing.

## Updating

Versions are pinned per package in `nix/pkgs/inbuxa-*.nix`. Upstream tags:
server and admin use `v<version>`, webmail uses `inbuxa-v<version>` (note the
prefix). To bump one:

1. Bump `version` in the package file.
2. Replace the source `hash` with `lib.fakeHash` and run `nix build .#<name>` —
   the failure prints the real `got: sha256-…`; paste it in. Repeat for the
   npm dependency hash (`npmDepsHash` for admin, `npmDeps` for webmail); the
   server has none.
3. If upstream changed files a `nix/pkgs/*-nix-fixes.patch` touches, the build
   fails at patch time — re-diff the patch against the new tag.
4. `nix flake check` to finish.

## Checks

```console
nix flake check
```

Builds all three packages (running their test suites: vitest for
admin/webmail, cargo tests + a `--version` smoke test for the server) and
evaluates the NixOS modules. On macOS the webmail suite skips two test files
that bind loopback addresses the darwin sandbox forbids (`127.0.0.2/.3`) and
one that needs a git worktree; the full suite runs on Linux.
