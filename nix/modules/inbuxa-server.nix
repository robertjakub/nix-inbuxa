{self}: {
  lib,
  pkgs,
  config,
  ...
}: let
  cfg = config.services.inbuxa-server;

  tomlFormat = pkgs.formats.toml {};

  generatedConfig = tomlFormat.generate "inbuxa-config.toml" cfg.settings;

  configPath =
    if cfg.configFile != null
    then cfg.configFile
    else if cfg.settings != {}
    then generatedConfig
    else "/var/lib/inbuxa/config.toml";

  # URL of a hosted sibling module (its own domain), or null. `or` keeps this
  # working when the sibling module isn't imported at all.
  siblingDomain = sibling: let
    m = config.services.${sibling} or null;
    hosted = (m.enable or false) && (m.webServer or "none") != "none" && (m.domain or null) != null;
  in
    if m != null && hosted
    then "https://${m.domain}"
    else null;

  adminUrl =
    if cfg.adminUrl != null
    then cfg.adminUrl
    else siblingDomain "inbuxa-admin";

  webmailUrl =
    if cfg.webmailUrl != null
    then cfg.webmailUrl
    else siblingDomain "inbuxa-webmail";

  # Runs as root (`+` ExecStartPre) so it also reaches files a manual restore
  # or an older deployment left with the wrong owner or mode. Metadata-only
  # and conditional: a healthy store costs one walk, nothing is copied, and
  # on a multi-GB tree only files whose owner or mode is actually wrong are
  # rewritten. Safe to kill mid-run: the next start re-applies.
  fixState = pkgs.writeShellScript "inbuxa-server-fix-state" ''
    state=/var/lib/inbuxa
    [ -d "$state" ] || exit 0
    ${pkgs.findutils}/bin/find "$state" ! -user inbuxa -exec ${pkgs.coreutils}/bin/chown inbuxa:inbuxa {} +
    ${pkgs.findutils}/bin/find "$state" -perm /077 -exec ${pkgs.coreutils}/bin/chmod go-rwx {} +
    ${pkgs.coreutils}/bin/chmod 700 "$state"
  '';
in {
  options.services.inbuxa-server = {
    enable = lib.mkEnableOption ''
      inbuxa, the mail server (JMAP, IMAP, POP3, ManageSieve and SMTP). On
      first start with no config it serves its bootstrap wizard on port 8080;
      the config it writes lives in {file}`/var/lib/inbuxa/config.toml` unless
      {option}`configFile` or {option}`settings` provide one.
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.inbuxa-server;
      defaultText = lib.literalExpression "inbuxa-server";
      description = "The inbuxa-server package to run.";
    };

    autoUpgrade = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run the package's `--upgrade-store` one-shot before the server
        starts, so a pending store-layout upgrade is applied and reported as
        its own visible start step. The pre-start's outcome doesn't gate the
        start: bootstrap first-starts have no store yet, and the server
        itself still migrates on boot (and refuses to serve when it can't).
        Because a large store can copy for minutes, this raises
        `TimeoutStartSec` to 1h; set false to migrate only by hand.
      '';
    };

    configFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        A TOML config file, used as-is via `CONFIG_PATH`. Prefer a writable
        location if you want the bootstrap wizard or recovery mode to be able
        to update it. Takes precedence over {option}`settings`.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = {};
      description = ''
        Declarative TOML config, rendered with `generators.toTOML` and passed
        as the config file (read-only: the bootstrap wizard cannot persist
        changes into it — use {option}`configFile` for a wizard-managed one).
        Ignored when {option}`configFile` is set.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open {option}`firewallPorts` in the firewall.";
    };

    webServer = lib.mkOption {
      type = lib.types.enum ["caddy" "nginx" "none"];
      default = "none";
      description = ''
        Which web server to put in front of the HTTP/JMAP/admin listener for
        TLS at the edge. Mail listeners (SMTP, IMAP, POP3, ManageSieve) keep
        their own TLS from the config. `none` (default) leaves the listeners
        standalone. Automatically trusts the proxy for X-Forwarded-For
        (`INBUXA_MAIL_PROXY_TRUSTED_NETWORKS = 127.0.0.1`) unless set in
        {option}`environment`.
      '';
    };

    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Virtual host name (e.g. `mail.example.com`) — required for {option}`webServer` caddy/nginx.";
    };

    httpPort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "The HTTP listener port (in {option}`settings`) that the fronted web server forwards to.";
    };

    credentials = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = ''
        Secrets, loaded via systemd `LoadCredential` and passed as
        `INBUXA_<NAME>_FILE` environment variables. Known names:
        `RECOVERY_ADMIN` (recovery-mode console login), `WEBMAIL_CLIENT_SECRET`
        (pairs with the webmail's `OAUTH_CLIENT_SECRET`; see also
        `INBUXA_WEBMAIL_URL` in {option}`environment`), `RELAY_JOIN_TOKEN`,
        `RELAY_KEY`, `EXPORT_S3_ACCESS_KEY` and `EXPORT_S3_SECRET_KEY`.
      '';
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {};
      description = ''
        Extra environment variables, e.g. `INBUXA_METRICS_PROMETHEUS_USERNAME`.
      '';
    };

    adminUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        URL of the admin console (`INBUXA_ADMIN_URL`) used by front-ends and
        scheduled reports. Defaults to `https://<domain>` when the
        {option}`services.inbuxa-admin` module is enabled and hosted.
      '';
    };

    webmailUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        URL of the webmail (`INBUXA_WEBMAIL_URL`), enabling the first-party
        webmail front-end together with
        {option}`credentials.WEBMAIL_CLIENT_SECRET`. Defaults to
        `https://<domain>` when the {option}`services.inbuxa-webmail` module
        is enabled and hosted.
      '';
    };

    firewallPorts = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [
        25
        465
        587 # SMTP
        143
        993 # IMAP
        110
        995 # POP3
        80
        443
        8080 # HTTP / JMAP / admin
        4190 # ManageSieve
      ];
      description = "Ports opened when {option}`openFirewall` is set. Adjust to the listeners in your config.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.configFile == null || cfg.settings == {};
        message = "services.inbuxa-server: settings are ignored when configFile is set — use one or the other";
      }
      {
        assertion = cfg.webServer == "none" || cfg.domain != null;
        message = "services.inbuxa-server.domain must be set when webServer is ${cfg.webServer}";
      }
    ];

    users.users.inbuxa = {
      isSystemUser = true;
      group = "inbuxa";
      description = "inbuxa mail server";
    };
    users.groups.inbuxa = {};

    systemd.services.inbuxa-server = {
      description = "inbuxa mail server";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target" "sops-nix.service"];
      wants = ["network-online.target"];

      environment = lib.mkMerge [
        {CONFIG_PATH = toString configPath;}
        cfg.environment
        (lib.optionalAttrs (adminUrl != null) {
          INBUXA_ADMIN_URL = adminUrl;
        })
        (lib.optionalAttrs (webmailUrl != null) {
          INBUXA_WEBMAIL_URL = webmailUrl;
        })
        (lib.mapAttrs' (name: _: lib.nameValuePair "INBUXA_${name}_FILE" "/run/credentials/inbuxa-server.service/${name}") cfg.credentials)
        (lib.optionalAttrs (
          cfg.webServer != "none" && !cfg.environment ? "INBUXA_MAIL_PROXY_TRUSTED_NETWORKS"
        ) {INBUXA_MAIL_PROXY_TRUSTED_NETWORKS = "127.0.0.1";})
      ];

      serviceConfig = {
        ExecStart = lib.getExe cfg.package;
        ExecStartPre = [
          "+${fixState}"
        ]
        ++ lib.optionals cfg.autoUpgrade [
          # `-`: bootstrap first-starts have no store for --upgrade-store to
          # talk about; the server's own boot remains the gate
          "-${lib.getExe cfg.package} --upgrade-store"
        ];
        TimeoutStartSec = lib.mkIf cfg.autoUpgrade (lib.mkDefault "1h");
        LoadCredential = lib.mapAttrsToList (name: path: "${name}:${path}") cfg.credentials;
        User = "inbuxa";
        Group = "inbuxa";
        StateDirectory = "inbuxa";
        Restart = "on-failure";
        RestartSec = 5;

        NoNewPrivileges = lib.mkDefault true;
        ProtectSystem = lib.mkDefault "strict";
        ProtectHome = lib.mkDefault true;
        PrivateTmp = lib.mkDefault true;
        PrivateDevices = lib.mkDefault true;
        PrivateIPC = lib.mkDefault true;
        RestrictAddressFamilies = lib.mkDefault ["AF_INET" "AF_INET6"];
        RestrictNamespaces = lib.mkDefault true;
        RestrictSUIDSGID = lib.mkDefault true;
        RestrictRealtime = lib.mkDefault true;
        LockPersonality = lib.mkDefault true;
        ProtectClock = lib.mkDefault true;
        ProtectHostname = lib.mkDefault true;
        ProtectKernelTunables = lib.mkDefault true;
        ProtectKernelModules = lib.mkDefault true;
        ProtectKernelLogs = lib.mkDefault true;
        ProtectControlGroups = lib.mkDefault true;
        SystemCallArchitectures = lib.mkDefault "native";
        UMask = lib.mkDefault "0077";
        # The service user cannot bind privileged ports (SMTP 25, IMAP 143, ...):
        # grant exactly the bind capability, drop everything else.
        AmbientCapabilities = lib.mkDefault ["CAP_NET_BIND_SERVICE"];
        CapabilityBoundingSet = lib.mkDefault ["CAP_NET_BIND_SERVICE"];
        TimeoutStopSec = 60;
      };

      unitConfig.DefaultDependencies = false;
    };

    services.caddy = lib.mkIf (cfg.webServer == "caddy") {
      enable = true;
      virtualHosts = lib.optionalAttrs (cfg.domain != null) {
        "${cfg.domain}".extraConfig = ''
          reverse_proxy 127.0.0.1:${toString cfg.httpPort}
        '';
      };
    };

    services.nginx = lib.mkIf (cfg.webServer == "nginx") {
      enable = true;
      virtualHosts = lib.optionalAttrs (cfg.domain != null) {
        "${cfg.domain}".locations."/" = {
          proxyPass = "http://127.0.0.1:${toString cfg.httpPort}";
          proxyWebsockets = true;
          extraConfig = "proxy_buffering off;";
        };
      };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall cfg.firewallPorts;
  };
}
