# Sonora (https://sonorahq.org): native music streaming client for Spotify,
# Apple Music, YouTube Music, Tidal, Deezer, Jellyfin, Plex, Subsonic, and
# local files. Upstream publishes Linux AppImages (x86_64 + arm64) on GitHub
# releases and builds them with the runtime environment it needs, so wrap the
# official AppImage in an FHS env with the optional WebKit sign-in view and
# GStreamer/ALSA plugins it expects from the host. `just update-package sonora`
# bumps the version and both architecture hashes.
{
  appimageTools,
  fetchurl,
  lib,
  nix-update,
  stdenv,
  writeShellScript,
}:

let
  pname = "sonora";
  version = "0.53.0";

  platform =
    {
      "x86_64-linux" = {
        asset = "x86_64";
        hash = "sha256-E2l2kR6K/vRgqaYTRC2ZRR6VtfhIAI6t8N+EBYDGsKo=";
      };
      "aarch64-linux" = {
        asset = "aarch64";
        hash = "sha256-waEGMFOaF9pcvg4J4ptkR50aye84VFmn5n7WnEhHbrM=";
      };
    }
    .${stdenv.hostPlatform.system} or (throw "sonora is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/sonorahq/sonora/releases/download/v${version}/sonora-v${version}-${platform.asset}.AppImage";
    inherit (platform) hash;
  };

  appimageContents = appimageTools.extract { inherit pname version src; };

  # nix-update derives the version from the GitHub release; the arm64 hash
  # lives in this same file, so refresh it from the aarch64 package set too.
  updateScript = writeShellScript "update-${pname}" ''
    set -euo pipefail
    attr="''${UPDATE_NIX_ATTR_PATH:-${pname}}"
    ${lib.getExe nix-update} --flake "$attr"
    ${stdenv.shell} ${./update-arch-hash.sh} "$attr" aarch64-linux src
  '';
in
appimageTools.wrapAppImage {
  inherit pname version;

  contents = appimageContents;

  # Expose the release artifact the way appimageTools.wrapType2 does: nix-update
  # needs pkg.src to find the version and rewrite the host-system hash.
  passthru = {
    inherit src;
    updateScript = updateScript;
  };

  # The AppImage relies on the host for its Vulkan loader and desktop stack.
  # Add the optional WebKit sign-in view, GStreamer audio sinks (autoaudiosink
  # lives in gst-plugins-good), and ALSA plugins for PipeWire/PulseAudio.
  extraPkgs =
    pkgs: with pkgs; [
      alsa-plugins
      glib-networking
      gst_all_1.gst-plugins-good
      webkitgtk_4_1
    ];

  # The FHS wrapper bypasses the AppImage runtime, so drop APPIMAGE lest the
  # app treat itself as a portable build.
  profile = ''
    unset APPIMAGE
  '';

  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/usr/share/applications/sonora.desktop \
      $out/share/applications/sonora.desktop

    for icon in ${appimageContents}/usr/share/icons/hicolor/*/apps/sonora.png; do
      size="$(basename "$(dirname "$(dirname "$icon")")")"
      install -Dm444 "$icon" "$out/share/icons/hicolor/$size/apps/sonora.png"
    done
    install -Dm444 ${appimageContents}/usr/share/icons/hicolor/scalable/apps/sonora.svg \
      $out/share/icons/hicolor/scalable/apps/sonora.svg

    mkdir -p $out/share/licenses
    cp -R ${appimageContents}/usr/share/doc/sonora $out/share/licenses/sonora
  '';

  meta = {
    description = "A native, familiar music streaming client";
    homepage = "https://sonorahq.org";
    downloadPage = "https://github.com/sonorahq/sonora/releases";
    changelog = "https://github.com/sonorahq/sonora/releases/tag/v${version}";
    license = with lib.licenses; [
      gpl3Plus
      ofl
      isc
    ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    maintainers = [ ];
    mainProgram = "sonora";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
