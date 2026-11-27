{self}: {
  lib,
  pkgs,
  config,
  ...
}: let
  cfg = config.services.inbuxa-webmail;
  credentialDir = "/run/credentials/inbuxa-webmail.service";
  # URL of a hosted sibling module (its own domain), or null. `or` keeps this
  # working when the sibling module isn't imported at all.
  siblingAdminUrl = let
    m = config.services.inbuxa-admin or null;
    hosted = (m.enable or false) && (m.webServer or "none") != "none" && (m.domain or null) != null;
  in
    if m != null && hosted
    then "https://${m.domain}"
    else null;

  publicUrl =
    if cfg.publicUrl != null
    then cfg.publicUrl
    else if cfg.domain != null
    then "https://${cfg.domain}"
    else null;

  adminUrl =
    if cfg.adminUrl != null
    then cfg.adminUrl
    else siblingAdminUrl;
in {
  options.services.inbuxa-webmail = {
    enable = lib.mkEnableOption "inbuxa-webmail, the JMAP webmail client for the inbuxa mail server";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.inbuxa-webmail;
      defaultText = lib.literalExpression "inbuxa-webmail";
      description = "The inbuxa-webmail package to run.";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address to listen on. The upstream default is `::` (all interfaces);
        this module defaults to loopback, for a reverse-proxy setup.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port to listen on.";
    };

    webServer = lib.mkOption {
      type = lib.types.enum ["caddy" "nginx" "none"];
      default = "none";
      description = ''
        Which web server to put in front of the service, for TLS at the edge.
        `none` (default) leaves the service standalone on
        {option}`host`:{option}`port`.
      '';
    };

    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Virtual host name (e.g. `mail.example.org`) — required for {option}`webServer` caddy/nginx.";
    };

    mailServerUrl = lib.mkOption {
      type = lib.types.str;
      description = ''
        URL of the inbuxa mail server this webmail talks to
        (`MAIL_SERVER_URL`), for example `https://mail.example.com`.
      '';
    };

    publicUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Externally visible URL of this webmail (`PUBLIC_URL`). Defaults to
        `https://<domain>` when {option}`webServer` is caddy/nginx.
      '';
    };

    adminUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        URL of the inbuxa admin console (`ADMIN_URL`) shown in the webmail's
        dashboard. Defaults to `https://<domain>` when the
        {option}`services.inbuxa-admin` module is enabled and hosted.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {};
      description = ''
        Extra environment variables for the server, e.g.
        `SESSION_BACKEND`, `SESSION_FILE`, `PUBLIC_URL`, `BASE_PATH`,
        `ADMIN_URL`, `MAIL_SERVERS_FILE`, `SETTINGS_*`. Secrets may also be
        given as files via {option}`services.inbuxa-webmail.credentials`.
      '';
    };

    credentials = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = ''
        Secrets, mapped to `<NAME>_FILE` environment variables pointing at
        systemd-credential files. Each attribute name is the environment
        variable (e.g. `OAUTH_CLIENT_SECRET`) and the value the host path
        loaded via `LoadCredential`.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open {option}`services.inbuxa-webmail.port` in the firewall.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.webServer == "none" || cfg.domain != null;
            message = "services.inbuxa-webmail.domain must be set when webServer is ${cfg.webServer}";
          }
          {
            assertion = cfg.credentials ? "APP_SECRET";
            message = ''
              services.inbuxa-webmail requires credentials.APP_SECRET — the
              server runs with NODE_ENV=production and refuses to start without
              a session-signing secret.
            '';
          }
        ];
      }

      {
        systemd.services.inbuxa-webmail = {
          description = "inbuxa-webmail (JMAP webmail client)";
          wantedBy = ["multi-user.target"];
          after = ["network-online.target" "sops-nix.service"];
          wants = ["network-online.target"];

          environment = lib.mkMerge [
            {
              HOST = cfg.host;
              PORT = toString cfg.port;
              MAIL_SERVER_URL = cfg.mailServerUrl;
              NODE_ENV = "production";
            }
            (lib.optionalAttrs (publicUrl != null) {PUBLIC_URL = publicUrl;})
            (lib.optionalAttrs (adminUrl != null) {ADMIN_URL = adminUrl;})
            cfg.settings
            (lib.mapAttrs' (name: _: lib.nameValuePair "${name}_FILE" "${credentialDir}/${name}") cfg.credentials)
          ];

          serviceConfig = {
            ExecStart = lib.getExe cfg.package;
            LoadCredential = lib.mapAttrsToList (name: path: "${name}:${path}") cfg.credentials;
            DynamicUser = true;
            Restart = "on-failure";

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
            CapabilityBoundingSet = lib.mkDefault "";
          };
        };
      }

      (lib.mkIf (cfg.webServer == "caddy") {
        services.caddy.enable = true;
        services.caddy.virtualHosts."${cfg.domain}".extraConfig = ''
          reverse_proxy ${cfg.host}:${toString cfg.port}
        '';
      })

      (lib.mkIf (cfg.webServer == "nginx") {
        services.nginx.enable = true;
        services.nginx.virtualHosts."${cfg.domain}".locations."/" = {
          proxyPass = "http://${cfg.host}:${toString cfg.port}";
          proxyWebsockets = true;
          extraConfig = "proxy_buffering off;";
        };
      })

      {
        networking.firewall.allowedTCPPorts =
          if cfg.webServer == "none"
          then lib.mkIf cfg.openFirewall [cfg.port]
          else [80 443];
      }
    ]
  );
}
