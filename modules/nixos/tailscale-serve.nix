{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.fr.tailscaleServe;

  # Ports listed in `ports` proxy to http://127.0.0.1:<same port>; `targets`
  # maps additional HTTPS ports to arbitrary local targets.
  mappings =
    lib.listToAttrs (
      map (port: lib.nameValuePair (toString port) "http://127.0.0.1:${toString port}") cfg.ports
    )
    // cfg.targets;

  validPort = port: builtins.match "[1-9][0-9]{0,4}" port != null && lib.toInt port <= 65535;
in
{
  options.fr.tailscaleServe = {
    ports = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      example = [ 8799 ];
      description = ''
        Local ports to publish over Tailscale Serve as HTTPS on the same port
        (`https://<tailnet-host>:<port>` proxied to `http://127.0.0.1:<port>`).
      '';
    };

    targets = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        "443" = "http://127.0.0.1:4096";
      };
      description = ''
        Additional or overridden Tailscale Serve HTTPS mappings keyed by
        HTTPS port, with the value being the local proxy target (for example
        `http://127.0.0.1:4096`). Overrides `ports` for the same port.
      '';
    };
  };

  config = lib.mkIf (mappings != { }) {
    assertions = [
      {
        assertion = config.services.tailscale.enable;
        message = "fr.tailscaleServe requires services.tailscale.enable = true.";
      }
      {
        assertion = lib.all validPort (builtins.attrNames cfg.targets);
        message = "fr.tailscaleServe.targets keys must be TCP ports (1-65535).";
      }
    ];

    # Pi Roam and other services that assume HTTPS for non-loopback hosts need
    # TLS termination in front of their loopback HTTP listeners. Tailscale
    # Serve terminates TLS with a valid MagicDNS certificate and only exposes
    # the endpoints to the tailnet.
    systemd.services.tailscale-serve = {
      description = "Serve local services over Tailscale HTTPS";
      wantedBy = [ "multi-user.target" ];
      after = [
        "tailscaled.service"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        i=0
        while [ "$i" -lt 60 ]; do
          state="$(${pkgs.tailscale}/bin/tailscale status --json 2>/dev/null | ${pkgs.jq}/bin/jq -r '.BackendState' 2>/dev/null || true)"
          if [ "$state" = "Running" ]; then break; fi
          i=$((i + 1))
          ${pkgs.coreutils}/bin/sleep 2
        done
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (httpsPort: target: ''
            i=0
            while ! ${pkgs.tailscale}/bin/tailscale serve --bg --yes --https=${httpsPort} ${lib.escapeShellArg target}; do
              i=$((i + 1))
              if [ "$i" -ge 30 ]; then exit 1; fi
              ${pkgs.coreutils}/bin/sleep 2
            done
          '') mappings
        )}
      '';
    };
  };
}
