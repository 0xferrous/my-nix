{ pkgs, ... }:

{
  xdg.configFile."herdr-core/config.toml".text = ''
    shell = ["${pkgs.nushell}/bin/nu"]
  '';
}
