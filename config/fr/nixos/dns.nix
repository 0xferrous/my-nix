{ config, lib, ... }:
let
  cfg = config.fr.public;
  stripScheme =
    host:
    if lib.hasPrefix "http://" host then
      lib.removePrefix "http://" host
    else if lib.hasPrefix "https://" host then
      lib.removePrefix "https://" host
    else
      host;
  caddyHosts = map stripScheme (lib.attrNames (config.services.caddy.virtualHosts or { }));
in
{
  config = lib.mkIf cfg.enable {
    services.resolved = {
      enable = lib.mkDefault true;
      settings.Resolve = {
        Cache = "yes";
        DNSOverTLS = lib.mkDefault "opportunistic";
        DNSSEC = lib.mkDefault "allow-downgrade";
        # Avahi owns mDNS on this host; do not run a second mDNS responder.
        MulticastDNS = lib.mkDefault "no";
        DNSStubListener = "yes";
        DNS = lib.mkDefault [
          "1.1.1.1#cloudflare-dns.com"
          "1.0.0.1#cloudflare-dns.com"
        ];
        FallbackDNS = lib.mkDefault [
          "1.1.1.1#cloudflare-dns.com"
          "1.0.0.1#cloudflare-dns.com"
          "9.9.9.9#dns.quad9.net"
          "149.112.112.112#dns.quad9.net"
        ];
      };
    };

    networking = {
      networkmanager = {
        # Keep /etc/resolv.conf pointed at systemd-resolved so link-specific
        # DNS (including Tailscale split DNS) is not bypassed.
        dns = lib.mkDefault "systemd-resolved";
      };
      hosts = lib.mkIf (caddyHosts != [ ]) {
        "127.0.0.1" = caddyHosts;
      };
    };
  };
}
