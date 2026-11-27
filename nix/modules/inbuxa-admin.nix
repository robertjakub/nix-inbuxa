{self}: {
  lib,
  pkgs,
  config,
  ...
}: let
  cfg = config.services.inbuxa-admin;
  servedRoot = pkgs.runCommand "inbuxa-admin-served-${cfg.package.version}" {src = cfg.package;} ''
    cp -r $src/share/inbuxa-admin $out
    chmod -R u+w $out
    substituteInPlace $out/index.html --replace-fail 'name="api-base-url" content=""' 'name="api-base-url" content="${cfg.apiBaseUrl}"'
    substituteInPlace $out/index.html --replace-fail 'name="oauth-client-id" content=""' 'name="oauth-client-id" content="${cfg.oauthClientId}"'
  '';
in {
  options.services.inbuxa-admin = {
    enable = lib.mkEnableOption ''
      inbuxa-admin, the admin console for the inbuxa mail server. By default
      it is only built and exposed as
      {option}`services.inbuxa-admin.servedRoot`; set {option}`webServer`
      to have it hosted.
    '';

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.inbuxa-admin;
      defaultText = lib.literalExpression "inbuxa-admin";
      description = "The inbuxa-admin package to serve.";
    };

    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Virtual host name (e.g. `admin.example.com`) — required for {option}`webServer` caddy/nginx.";
    };

    webServer = lib.mkOption {
      type = lib.types.enum ["caddy" "nginx" "none"];
      default = "none";
      description = ''
        Which web server to wire the console into. `none` (default) leaves
        the configuration to you — point your server's root at
        {option}`services.inbuxa-admin.servedRoot`.
      '';
    };

    servedRoot = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = ''
        The console's static files with the `api-base-url` and
        `oauth-client-id` substitutions applied. Read-only output for
        {option}`webServer = "none"` setups.
      '';
    };

    apiBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        URL the browser uses for API calls. Empty (default) keeps the app on
        its own origin, with `/api/*` reverse-proxied to the mail server;
        set it to the mail server's URL to have the browser call it directly
        (the server must then allow that origin's CORS).
      '';
    };

    oauthClientId = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Value for the `oauth-client-id` meta tag: the client id the console
        presents to the mail server's OAuth provider. Empty (default) keeps
        the app's own behavior.
      '';
    };

    proxyBackend = lib.mkOption {
      type = lib.types.str;
      default = "http://127.0.0.1:8080";
      description = ''
        Address of the inbuxa server that `/api/*` is reverse-proxied to.
        Only used in same-origin mode ({option}`apiBaseUrl` empty).
      '';
    };

    extraConfig = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Appended to the virtual host config of {option}`webServer`.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open ports 80 and 443 in the firewall.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.webServer == "none" || cfg.domain != null;
            message = "services.inbuxa-admin.domain must be set when webServer is ${cfg.webServer}";
          }
        ];
      }

      (lib.mkIf (cfg.webServer == "caddy") {
        services.caddy.enable = true;

        services.caddy.virtualHosts = lib.optionalAttrs (cfg.domain != null) {
          "${cfg.domain}".extraConfig =
            ''
              ${lib.optionalString (cfg.apiBaseUrl == "") ''
                handle /api/* {
                    reverse_proxy ${cfg.proxyBackend}
                }
              ''}
              handle {
                  root * ${servedRoot}
                  encode gzip
                  try_files {path} /index.html
                  file_server
              }
            ''
            + cfg.extraConfig;
        };
      })

      (lib.mkIf (cfg.webServer == "nginx") {
        services.nginx.enable = true;

        services.nginx.virtualHosts = lib.optionalAttrs (cfg.domain != null) {
          "${cfg.domain}" = {
            extraConfig = cfg.extraConfig;
            locations =
              lib.optionalAttrs (cfg.apiBaseUrl == "") {
                "/api/" = {
                  proxyPass = cfg.proxyBackend;
                  proxyWebsockets = true;
                  extraConfig = ''
                    proxy_set_header Host $host;
                    proxy_set_header X-Forwarded-Proto $scheme;
                  '';
                };
              }
              // {
                "/" = {
                  root = servedRoot;
                  tryFiles = "$uri /index.html";
                };
              };
          };
        };
      })

      {
        services.inbuxa-admin.servedRoot = servedRoot;
        networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [80 443];
      }
    ]
  );
}
