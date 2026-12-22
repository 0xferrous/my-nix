{
  lib,
  myNixInputs,
  ...
}:

# NixOS 26.11 removed the scripted initrd and the
# `boot.initrd.systemd.enable` option. Ash v0.1.17 still sets it to `true` in
# ash-guest-store.nix even though systemd stage 1 is now unconditional.
# Patch that line out at evaluation time until Ash publishes a 26.11-compatible
# release; the rest of the module only uses supported systemd-initrd options.
let
  ashSrc = "${myNixInputs.ash-stable}";
  ashModules = "${ashSrc}/nix/modules";
  patchedStore = builtins.toFile "ash-guest-store.nix" (
    lib.replaceStrings [ "boot.initrd.systemd.enable = true;" ] [ "" ] (
      builtins.readFile "${ashModules}/ash-guest-store.nix"
    )
  );
  patchedGuest = builtins.toFile "ash-guest.nix" (
    lib.replaceStrings
      [
        "./ash-guest-boot.nix"
        "./ash-guest-qga.nix"
        "./ash-guest-ssh.nix"
        "./ash-guest-store.nix"
      ]
      [
        "${ashModules}/ash-guest-boot.nix"
        "${ashModules}/ash-guest-qga.nix"
        "${ashModules}/ash-guest-ssh.nix"
        patchedStore
      ]
      (builtins.readFile "${ashModules}/ash-guest.nix")
  );
in
{
  imports = [ (import patchedGuest) ];
}
