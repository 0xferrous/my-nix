{ config, lib, ... }:
let
  cfg = config.fr.public;
in
{
  config = lib.mkIf cfg.enable {
    services.windows-vm = {
      enable = lib.mkDefault true;
      # Runtime secret; read by windows-vm launch/app as well as the VM unit.
      # Override in private config to use a different secret path or null.
      passwordFile = lib.mkDefault "/run/secrets/windows-vm-password";
      allowedUsers = lib.mkDefault (lib.optional (cfg.user != "") cfg.user);
    };
  };
}
