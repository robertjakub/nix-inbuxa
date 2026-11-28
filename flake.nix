{
  description = "inbuxa mail server, admin console and webmail";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = {
    self,
    nixpkgs,
  }: let
    systems = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
    forAllSystems = nixpkgs.lib.genAttrs systems;
  in {
    packages = forAllSystems (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
      in rec {
        inbuxa-server = pkgs.callPackage ./nix/pkgs/inbuxa-server.nix {};
        inbuxa-admin = pkgs.callPackage ./nix/pkgs/inbuxa-admin.nix {};
        inbuxa-webmail = pkgs.callPackage ./nix/pkgs/inbuxa-webmail.nix {};
        inbuxa-cli = pkgs.callPackage ./nix/pkgs/inbuxa-cli.nix {};
        default = inbuxa-server;
      }
    );

    overlays.default = final: prev: {
      inherit (self.packages.${final.stdenv.hostPlatform.system}) inbuxa-server inbuxa-admin inbuxa-webmail inbuxa-cli;
    };

    nixosModules.inbuxa-webmail = import ./nix/modules/inbuxa-webmail.nix {inherit self;};

    nixosModules.inbuxa-admin = import ./nix/modules/inbuxa-admin.nix {inherit self;};

    nixosModules.inbuxa-server = import ./nix/modules/inbuxa-server.nix {inherit self;};

    nixosModules.default = {
      imports = [
        self.nixosModules.inbuxa-webmail
        self.nixosModules.inbuxa-admin
        self.nixosModules.inbuxa-server
      ];
    };

    formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.alejandra);

    checks = forAllSystems (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
      in
        {
          inbuxa-admin = self.packages.${system}.inbuxa-admin;
          inbuxa-webmail = self.packages.${system}.inbuxa-webmail;
          inbuxa-server = self.packages.${system}.inbuxa-server;
          inbuxa-cli = self.packages.${system}.inbuxa-cli;
        }
        // nixpkgs.lib.optionalAttrs (nixpkgs.lib.hasSuffix "-linux" system) {
          # Eval-only module checks: force the NixOS module configs without
          # touching a bootloader, so they stay cheap and pass on any host.
          inbuxa-webmail-module = let
            eval = nixpkgs.lib.nixosSystem {
              inherit system;
              modules = [
                self.nixosModules.inbuxa-webmail
                {
                  services.inbuxa-webmail = {
                    enable = true;
                    mailServerUrl = "http://127.0.0.1:8080";
                  };
                }
              ];
            };
          in
            pkgs.runCommand "inbuxa-webmail-module-eval" {} ''
              test "${toString eval.config.services.inbuxa-webmail.port}" = "8080"
              test -n "${eval.config.systemd.services.inbuxa-webmail.serviceConfig.ExecStart}"
              touch $out
            '';

          inbuxa-admin-module = let
            eval = nixpkgs.lib.nixosSystem {
              inherit system;
              modules = [
                self.nixosModules.inbuxa-admin
                {
                  services.inbuxa-admin = {
                    enable = true;
                    domain = "admin.example.com";
                    webServer = "caddy";
                  };
                }
              ];
            };
          in
            pkgs.runCommand "inbuxa-admin-module-eval" {} ''
              test "${toString eval.config.services.caddy.enable}" = "true"
              test -n "${eval.config.services.inbuxa-admin.servedRoot}"
              touch $out
            '';

          inbuxa-server-module = let
            eval = nixpkgs.lib.nixosSystem {
              inherit system;
              modules = [
                self.nixosModules.inbuxa-server
                {
                  services.inbuxa-server = {
                    enable = true;
                    settings = {
                      server.hostname = "mail.example.com";
                      storage.data = "rocksdb";
                    };
                  };
                }
              ];
            };
          in
            pkgs.runCommand "inbuxa-server-module-eval" {} ''
              test -n "${eval.config.systemd.services.inbuxa-server.serviceConfig.ExecStart}"
              test "${eval.config.systemd.services.inbuxa-server.serviceConfig.User}" = "inbuxa"
              test "${toString eval.config.users.users.inbuxa.isSystemUser}" = "true"
              case "${toString eval.config.systemd.services.inbuxa-server.serviceConfig.ExecStartPre}" in
                *"inbuxa-server-fix-state"*"--upgrade-store") ;;
                *) echo "ExecStartPre should fix state perms, then run --upgrade-store" >&2; exit 1 ;;
              esac
              test "${toString eval.config.systemd.services.inbuxa-server.serviceConfig.TimeoutStartSec}" = "1h"
              case "${eval.config.systemd.services.inbuxa-server.environment.CONFIG_PATH}" in
                /nix/store/*-inbuxa-config.toml) ;;
                *) echo "CONFIG_PATH should be the generated settings file" >&2; exit 1 ;;
              esac
              touch $out
            '';
        }
    );

    apps = forAllSystems (system: {
      inbuxa-server = {
        type = "app";
        program = "${self.packages.${system}.inbuxa-server}/bin/inbuxa";
        meta.description = "inbuxa mail server";
      };
      inbuxa-webmail = {
        type = "app";
        program = "${self.packages.${system}.inbuxa-webmail}/bin/inbuxa-webmail";
        meta.description = "inbuxa webmail client";
      };
      inbuxa-cli = {
        type = "app";
        program = "${self.packages.${system}.inbuxa-cli}/bin/inbuxa-cli";
        meta.description = "inbuxa command-line admin client";
      };
      default = self.apps.${system}.inbuxa-server;
    });
  };
}
