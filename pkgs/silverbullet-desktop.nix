# SilverBullet Desktop (https://silverbullet.md/desktop): the Electron edition
# of SilverBullet that opens local folders as spaces and keeps its own offline
# client bundle.
#
# Not in nixpkgs: nixpkgs only packages the open-source `silverbullet` server
# and `silverbullet-cli`. The desktop app is a closed-source Electron build
# distributed only as AppImages (plus dmg/exe/flatpak) from
# release.silverbullet.md behind a versioned `artifacts/<version>/` path, so
# wrap the official artifact instead of reproducing the build.
#
# The app is free for personal use and education; commercial use requires a
# paid "Desktop Pro" licence, which is why this package is unfree. It ships its
# own Chromium runtime plus a `silverbullet-desktop-backend` server binary and
# native libnotify/libappindicator helpers under `usr/lib`, so wrap it in an
# FHS environment (like pkgs/hibi.nix) rather than patching RPATHs.
#
# The bundled electron-updater still points at release.silverbullet.md. Updates
# cannot be installed into the read-only store, so refresh this package instead:
# run ./silverbullet-desktop-update.sh (or `just update-silverbullet-desktop`) to
# bump the version and both architecture hashes.
#
# Being unfree, it needs to be allowed where it is installed, e.g.
# `nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg ==
# "silverbullet-desktop";`. This flake's own `packages`/`legacyPackages` outputs
# already allow that name.
{
  appimageTools,
  fetchurl,
  lib,
  stdenv,
}:

let
  pname = "silverbullet-desktop";
  version = "2.12.1";
  releaseBase = "https://release.silverbullet.md/electron/artifacts/${version}/linux";

  platform =
    {
      "x86_64-linux" = {
        asset = "x64";
        elfArch = "x86_64";
        hash = "sha512-D64v9zL+FJROkgdz93Vu1zE9cVYyIKNtrkFgVtp6d/YwEOdzbJqtc4Ym3helI+am01yVWZdglwPy6QedL1a5lQ==";
      };
      "aarch64-linux" = {
        asset = "arm64";
        elfArch = "arm64";
        hash = "sha512-eNsgOk7YCeDTRbufXrUow6MIAi9cOxmlUbWVvEZklAEBq0DC8LrjJAio+TJ+STazaqSVb3jwcTxbXsAeYLzlVQ==";
      };
    }
    .${stdenv.hostPlatform.system}
      or (throw "${pname} is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "${releaseBase}/${platform.asset}/SilverBullet-${version}-linux-${platform.elfArch}.AppImage";
    inherit (platform) hash;
  };

  appimageContents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapAppImage {
  inherit pname version;

  contents = appimageContents;

  # Expose the release artifact so the update script (and `nix eval`) can read
  # its URL and hash, as appimageTools.wrapType2 does.
  passthru = {
    inherit src;
    updateScript = [
      "${stdenv.shell}"
      "${./silverbullet-desktop-update.sh}"
    ];
  };

  # The upstream AppDir ships an empty silverbullet.desktop and
  # silverbullet.xml, so install our own desktop entry instead.
  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/usr/share/icons/hicolor/512x512/apps/silverbullet.png \
      $out/share/icons/hicolor/512x512/apps/silverbullet.png
    for size in 16 24 32 48 64 128 256; do
      install -Dm444 ${appimageContents}/usr/share/icons/hicolor/''${size}x''${size}/apps/silverbullet.png \
        $out/share/icons/hicolor/''${size}x''${size}/apps/silverbullet.png
    done

    install -Dm444 ${./silverbullet-desktop.desktop} \
      $out/share/applications/silverbullet-desktop.desktop
    substituteInPlace $out/share/applications/silverbullet-desktop.desktop \
      --replace-fail '@exec@' "$out/bin/${pname}"
  '';

  # Keep the app from treating its immutable store path as a portable AppImage.
  profile = ''
    unset APPIMAGE
  '';

  meta = {
    description = "SilverBullet desktop app for local Markdown spaces, powered by the open-source SilverBullet server";
    homepage = "https://silverbullet.md/desktop";
    downloadPage = "https://silverbullet.md/desktop/download";
    # Free for personal use and education; commercial use requires Desktop Pro.
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = pname;
  };
}
