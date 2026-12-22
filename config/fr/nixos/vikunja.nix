{ config, lib, ... }:
let
  cfg = config.fr.public;
  caddyListenAddresses = [
    "127.0.0.1"
    "::1"
  ];
  caddyLogFormat = ''
    output stderr
    format console
  '';
in
{
  config = lib.mkIf cfg.enable {
    services.vikunja = {
      enable = lib.mkDefault false;
      address = lib.mkDefault "0.0.0.0";
      frontendScheme = lib.mkDefault "http";
      frontendHostname = lib.mkDefault "vikunja.localhost";
    };

    services.caddy.virtualHosts = lib.mkIf config.services.vikunja.enable {
      "http://vikunja.localhost" = {
        listenAddresses = caddyListenAddresses;
        logFormat = caddyLogFormat;
        extraConfig = ''
          header X-Caddy-Vhost vikunja
          handle_path /__caddy_probe {
            respond "vikunja" 200
          }
          reverse_proxy 127.0.0.1:${toString config.services.vikunja.port}
        '';
      };
    };

    networking.hosts = lib.mkIf config.services.vikunja.enable {
      "127.0.0.1" = [ "vikunja.localhost" ];
      "::1" = [ "vikunja.localhost" ];
    };
  };
}
