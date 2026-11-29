{
  config,
  lib,
  ...
}:
{
  fr.symlinks.configFiles."niri/config.kdl".target = "config/fr/home/niri/config.kdl";
  fr.symlinks.configFiles."niri/screenshot.nu".target = "config/fr/home/niri/screenshot.nu";
  fr.symlinks.configFiles."niri/keybindings.nu".target = "config/fr/home/niri/keybindings.nu";

  # GlobalShortcuts portal backends (such as niri-global-shortcuts-portal) write
  # the shortcuts an application registered into a generated include that niri
  # watches and live-reloads. niri rejects a missing include, so create the file
  # up front; it stays empty until an application binds something.
  home.activation.niriPortalShortcuts = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    portalShortcuts="$HOME/.config/niri/portal-shortcuts.kdl"
    if [ ! -e "$portalShortcuts" ]; then
      run install -Dm600 /dev/null "$portalShortcuts"
    fi
  '';
}
