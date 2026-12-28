# Rakazo desktop client (Electron): the GUI client for a Rakazo server, with
# optional local computer access. Upstream publishes a Linux AppImage (x64
# only), so wrap the official release artifact in an FHS environment and
# install a desktop entry and icon. `just update-package rakazo-desktop`
# refreshes the version and hash.
{
  appimageTools,
  fetchurl,
  lib,
  makeWrapper,
  nix-update-script,
  stdenv,
}:

let
  pname = "rakazo-desktop";
  version = "0.47.0";

  platform =
    {
      "x86_64-linux" = { };
    }
    .${stdenv.hostPlatform.system}
      or (throw "${pname} is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/elie222/rakazo/releases/download/v${version}/Rakazo-${version}.AppImage";
    hash = "sha512-q/Ov2UKWmK3gLOjHXP976A6tvpUcSqGzLLBbazELfsd+Jp9gYrsN8xH5q4dXFZ/QfWatW+x42ufFEEu6uZEBUA==";
  };

  appimageContents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapAppImage {
  inherit pname version;

  contents = appimageContents;

  passthru = {
    inherit src;
    updateScript = nix-update-script {
      extraArgs = [ "--flake" ];
    };
  };

  # The AppImage runtime is bypassed by the FHS wrapper, so unset APPIMAGE and
  # disable electron-updater's in-place updates against the read-only store.
  profile = ''
    unset APPIMAGE
    export RAKAZO_DISABLE_AUTO_UPDATE=1
  '';

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/rakazo.desktop \
      $out/share/applications/rakazo-desktop.desktop
    substituteInPlace $out/share/applications/rakazo-desktop.desktop \
      --replace-fail "Exec=AppRun --no-sandbox %U" "Exec=rakazo-desktop %U" \
      --replace-fail "Icon=rakazo" "Icon=rakazo-desktop"

    install -Dm444 ${appimageContents}/usr/share/icons/hicolor/1024x1024/apps/rakazo.png \
      $out/share/icons/hicolor/1024x1024/apps/rakazo-desktop.png

    # Electron's setuid sandbox cannot work from an extracted AppImage in the
    # Nix store, so pass --no-sandbox for both desktop and terminal launches.
    . ${makeWrapper}/nix-support/setup-hook
    wrapProgram "$out/bin/${pname}" --add-flags "--no-sandbox"
  '';

  meta = {
    description = "Rakazo desktop client for AI bots, connecting to Rakazo Cloud or a self-hosted server";
    longDescription = ''
      The Rakazo desktop app is the GUI client for a Rakazo server. It can
      connect to Rakazo Cloud or a self-hosted instance, and on supported
      platforms can also run a local server with Docker. This package wraps
      the official x86_64 Linux AppImage.
    '';
    homepage = "https://github.com/elie222/rakazo";
    downloadPage = "https://github.com/elie222/rakazo/releases";
    changelog = "https://github.com/elie222/rakazo/releases/tag/v${version}";
    license = lib.licenses.asl20;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    maintainers = [ ];
    mainProgram = pname;
    platforms = [ "x86_64-linux" ];
  };
}
