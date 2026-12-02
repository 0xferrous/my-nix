{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.fr.services.beancountIo;

  # `bea` is a one-shot CLI, so the unit runs it to completion and the timer
  # decides when it runs again. Global flags come before the subcommand.
  argv = [
    "${cfg.package}/bin/bea"
  ]
  ++ lib.optionals (cfg.ledger != null) [
    "--file"
    cfg.ledger
  ]
  ++ cfg.globalArgs
  ++ cfg.command;
in
{
  options.fr.services.beancountIo = {
    enable = lib.mkEnableOption "the scheduled Beancount.io ledger service";

    package = lib.mkOption {
      type = lib.types.package;
      # Call the package expression here rather than defaulting to
      # `pkgs.beancount-io`, so the module works without this flake's overlay.
      default = pkgs.callPackage ../../pkgs/beancount-io.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../pkgs/beancount-io.nix { }";
      description = "Package providing the `bea` executable. This module only wires the unit; add it to `home.packages` to run `bea` interactively.";
    };

    ledger = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/user/books/main.bean";
      description = ''
        Ledger entry file passed to every run as `--file`. Leave null to let
        `bea` discover `main.bean` from the run's working directory.
      '';
    };

    command = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "check" ];
      example = [
        "cloud"
        "ledger"
        "create"
      ];
      description = ''
        `bea` subcommand and arguments to run. The default validates the
        ledger; any subcommand works, as long as it finishes on its own.
      '';
    };

    globalArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "--json" ];
      description = "Extra global `bea` options placed before the subcommand.";
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        BEA_OFFLINE = "1";
      };
      description = "Environment variables for the service, e.g. `BEA_*` settings.";
    };

    onCalendar = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "daily";
      example = "*-*-* 06:00:00";
      description = ''
        systemd calendar expression for the timer. Null runs the service once
        at login instead, with no timer.
      '';
    };

    persistent = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Run a missed timer window as soon as possible (systemd `Persistent`).";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.user.services.beancount-io = {
      Unit.Description = "Beancount.io ledger ${lib.concatStringsSep " " cfg.command}";

      Service = {
        Type = "oneshot";
        ExecStart = lib.escapeShellArgs argv;
        Environment = lib.mapAttrsToList (name: value: "${name}=${value}") cfg.environment;
        # Keep a scheduled background run from competing with interactive work.
        Nice = 10;
        IOSchedulingClass = "idle";
      }
      # `bea` includes resolve relative to the ledger's directory, so run there
      # when a ledger is configured and stay in $HOME otherwise.
      // lib.optionalAttrs (cfg.ledger != null) {
        WorkingDirectory = builtins.dirOf cfg.ledger;
      };

      Install.WantedBy = lib.optionals (cfg.onCalendar == null) [ "default.target" ];
    };

    systemd.user.timers.beancount-io = lib.mkIf (cfg.onCalendar != null) {
      Unit.Description = "Scheduled Beancount.io ledger ${lib.concatStringsSep " " cfg.command}";
      Timer = {
        OnCalendar = cfg.onCalendar;
        Persistent = cfg.persistent;
        Unit = "beancount-io.service";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
