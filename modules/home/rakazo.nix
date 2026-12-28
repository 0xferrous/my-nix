{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.fr.services.rakazo;

  # Keep the generated secrets outside the Nix store. Existing files are never
  # replaced, so credentials and provider settings survive rebuilds.
  envDir = builtins.dirOf cfg.envFile;

  waitForPostgres = pkgs.writeShellScript "rakazo-wait-postgres" ''
    attempt=0
    while [ "$attempt" -lt 120 ]; do
      if ${cfg.postgres.package}/bin/pg_isready \
        -h ${lib.escapeShellArg cfg.postgres.host} \
        -p ${toString cfg.postgres.port} \
        -q; then
        exit 0
      fi
      attempt=$((attempt + 1))
      ${pkgs.coreutils}/bin/sleep 0.5
    done
    echo "PostgreSQL did not become ready" >&2
    exit 1
  '';

  runRole =
    role:
    lib.escapeShellArgs [
      "${pkgs.nushell}/bin/nu"
      (toString ./rakazo-run.nu)
      role
      "${cfg.package}/bin"
      cfg.stateDir
      cfg.apiHost
      (toString cfg.apiPort)
      cfg.webHost
      (toString cfg.webPort)
      (lib.boolToString cfg.postgres.enable)
      cfg.postgres.host
      (toString cfg.postgres.port)
      cfg.postgres.owner
      cfg.postgres.database
      cfg.sandboxProvider
      (lib.concatStringsSep "," cfg.allowedHosts)
    ];
in
{
  options.fr.services.rakazo = {
    enable = lib.mkEnableOption "the self-hosted Rakazo server";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/rakazo.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/rakazo.nix { }";
      description = "Package providing the Rakazo server and CLI.";
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.home.homeDirectory}/.local/share/rakazo";
      defaultText = lib.literalExpression "\${config.home.homeDirectory}/.local/share/rakazo";
      description = "Directory for Rakazo data and the local PostgreSQL cluster.";
    };

    envFile = lib.mkOption {
      type = lib.types.str;
      default = "${config.xdg.configHome}/rakazo/rakazo.env";
      defaultText = lib.literalExpression "\${config.xdg.configHome}/rakazo/rakazo.env";
      description = ''
        Environment file holding Rakazo secrets and optional provider settings.
        It is created on first activation with generated secrets and is never
        overwritten afterwards.
      '';
    };

    apiHost = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address on which the Rakazo API listens.";
    };

    apiPort = lib.mkOption {
      type = lib.types.port;
      default = 3100;
      description = "Port on which the Rakazo API listens.";
    };

    webHost = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address on which the Rakazo web app listens.";
    };

    webPort = lib.mkOption {
      type = lib.types.port;
      default = 5173;
      description = "Port on which the Rakazo web app listens.";
    };

    allowedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "rakazo.example.com" ];
      description = ''
        Extra hostnames accepted by the web server beyond `localhost` and IP
        addresses (`RAKAZO_ALLOWED_HOSTS`).
      '';
    };

    sandboxProvider = lib.mkOption {
      type = lib.types.str;
      default = "none";
      example = "e2b";
      description = ''
        Default computer provider (`SANDBOX_PROVIDER`). Remote providers still
        require their credentials in the environment file.
      '';
    };

    postgres = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run a local PostgreSQL user service for Rakazo.";
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.postgresql_18;
        defaultText = lib.literalExpression "pkgs.postgresql_18";
        description = "PostgreSQL package used for the local cluster.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Address on which the local PostgreSQL cluster listens.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 55432;
        description = "Port on which the local PostgreSQL cluster listens.";
      };

      owner = lib.mkOption {
        type = lib.types.str;
        default = "rakazo";
        description = "PostgreSQL owner role used for migrations.";
      };

      database = lib.mkOption {
        type = lib.types.str;
        default = "rakazo";
        description = "Database name used by Rakazo.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    home.activation.rakazoEnv = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      state_dir=${lib.escapeShellArg cfg.stateDir}
      env_file=${lib.escapeShellArg cfg.envFile}
      ${pkgs.coreutils}/bin/mkdir -p "$state_dir" ${lib.escapeShellArg envDir}
      if [ ! -e "$env_file" ]; then
        (
          umask 077
          {
            printf '%s\n' \
              'NODE_ENV=production' \
              "BETTER_AUTH_SECRET=$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
              "ENCRYPTION_KEY=$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
              "SCREEN_PROXY_SECRET=$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
              "SANDBOX_SUPERVISOR_TOKEN=$(${pkgs.openssl}/bin/openssl rand -hex 32)" \
              "RAKAZO_APP_PASSWORD=$(${pkgs.openssl}/bin/openssl rand -hex 16)" \
              'CONTENT_ENCRYPTION=on' \
              'SECRET_STORE=encrypted' \
              '# Optional provider keys and overrides, for example:' \
              '# OPENROUTER_API_KEY=' \
              '# SANDBOX_PROVIDER=e2b' \
              '# E2B_API_KEY='
          } > "$env_file"
        )
        ${pkgs.coreutils}/bin/chmod 600 "$env_file"
      fi
    '';

    systemd.user.services.rakazo-postgres = lib.mkIf cfg.postgres.enable {
      Unit = {
        Description = "Rakazo PostgreSQL database";
        After = [ "network.target" ];
      };
      Service = {
        ExecStartPre = lib.escapeShellArgs [
          "${pkgs.nushell}/bin/nu"
          (toString ./rakazo-postgres-init.nu)
          cfg.stateDir
          "${cfg.postgres.package}/bin"
          (toString cfg.postgres.port)
          cfg.postgres.owner
          cfg.postgres.database
        ];
        ExecStart = lib.escapeShellArgs [
          "${cfg.postgres.package}/bin/postgres"
          "-D"
          "${cfg.stateDir}/postgres"
          "-h"
          cfg.postgres.host
          "-p"
          (toString cfg.postgres.port)
          "-k"
          "${cfg.stateDir}/postgres-run"
        ];
        Restart = "on-failure";
        RestartSec = 2;
        KillSignal = "SIGINT";
        TimeoutStopSec = 30;
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.rakazo-migrate = {
      Unit = {
        Description = "Rakazo database migrations";
      }
      // lib.optionalAttrs cfg.postgres.enable {
        Requires = [ "rakazo-postgres.service" ];
        After = [ "rakazo-postgres.service" ];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        EnvironmentFile = cfg.envFile;
        ExecStart = runRole "migrate";
      }
      // lib.optionalAttrs cfg.postgres.enable {
        ExecStartPre = "${waitForPostgres}";
      };
    };

    systemd.user.services.rakazo-api = {
      Unit = {
        Description = "Rakazo API";
        After = [ "rakazo-migrate.service" ] ++ lib.optional cfg.postgres.enable "rakazo-postgres.service";
        Requires = [ "rakazo-migrate.service" ];
      };
      Service = {
        EnvironmentFile = cfg.envFile;
        ExecStart = runRole "api";
        Restart = "on-failure";
        RestartSec = 2;
        LimitNOFILE = 1048576;
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.rakazo-worker = {
      Unit = {
        Description = "Rakazo worker";
        After = [ "rakazo-migrate.service" ] ++ lib.optional cfg.postgres.enable "rakazo-postgres.service";
        Requires = [ "rakazo-migrate.service" ];
      };
      Service = {
        EnvironmentFile = cfg.envFile;
        ExecStart = runRole "worker";
        Restart = "on-failure";
        RestartSec = 2;
        LimitNOFILE = 1048576;
        KillSignal = "SIGUSR2";
        TimeoutStopSec = 1800;
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.rakazo-web = {
      Unit = {
        Description = "Rakazo web app";
        After = [ "rakazo-api.service" ];
        Wants = [ "rakazo-api.service" ];
      };
      Service = {
        EnvironmentFile = cfg.envFile;
        ExecStart = runRole "web";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
