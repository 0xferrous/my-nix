# Kimochi (https://github.com/hamstu/kimochi): on-screen OCR, pop-up
# dictionaries and text-hooker overlay for reading Japanese in games, visual
# novels and manga.
#
# Upstream also maintains a Nix source build, but the official Linux `.deb`
# releases (x86_64 + arm64) already bundle the frontend, OCR runtime, Screen AI
# worker and the x64/x86 Windows text/voice hook helpers, so wrap that Tauri
# bundle instead of rebuilding the whole Rust/npm/Windows-cross project here.
# Keep the deb layout (`bin/../lib/Kimochi`) because the binary locates its
# resources relative to the executable. `just update-package kimochi` bumps the
# version and both architecture hashes.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  wrapGAppsHook3,
  nix-update,
  writeShellScript,
  dbus,
  gdk-pixbuf,
  glib,
  gtk3,
  gtk-layer-shell,
  libayatana-appindicator,
  libsoup_3,
  librsvg,
  libavif,
  openssl,
  pipewire,
  udev,
  wayland,
  webkitgtk_4_1,
  xdotool,
  gst_all_1,
}:

let
  pname = "kimochi";
  version = "1.4.0";

  platform =
    {
      "x86_64-linux" = {
        asset = "amd64";
        hash = "sha256-1YEtNg3bafpfF76vdaxNUANbWeoHrpNdpSI9CKRUKqc=";
      };
      "aarch64-linux" = {
        asset = "arm64";
        hash = "sha256-hSgW/57KYZAxrk3OLbyTcFev4aemr54LsXCsyIphyiw=";
      };
    }
    .${stdenv.hostPlatform.system}
      or (throw "${pname} is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/hamstu/kimochi/releases/download/v${version}/Kimochi_${version}_${platform.asset}.deb";
    inherit (platform) hash;
  };

  gstPlugins = with gst_all_1; [
    gstreamer
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-libav
  ];

  runtimeLibraries = [
    dbus
    gdk-pixbuf
    glib
    gtk3
    gtk-layer-shell
    libayatana-appindicator
    libsoup_3
    librsvg
    libavif
    openssl
    pipewire
    udev
    wayland
    webkitgtk_4_1
    xdotool
  ]
  ++ gstPlugins;

  # nix-update derives the version from the GitHub release; the arm64 hash
  # lives in this same file, so refresh it from the aarch64 package set too.
  updateScript = writeShellScript "update-${pname}" ''
    set -euo pipefail
    attr="''${UPDATE_NIX_ATTR_PATH:-${pname}}"
    ${lib.getExe nix-update} --flake "$attr"
    ${stdenv.shell} ${./update-arch-hash.sh} "$attr" aarch64-linux src
  '';
in
stdenv.mkDerivation (finalAttrs: {
  inherit pname version src;

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    wrapGAppsHook3
  ];

  buildInputs = runtimeLibraries ++ [ stdenv.cc.cc.lib ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x "$src" unpacked
    sourceRoot=unpacked
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    # Keep the deb layout (bin/../lib/Kimochi): the binary locates its bundled
    # OCR/hook/screen-capture resources relative to the executable.
    mkdir -p "$out"
    cp -a usr/bin usr/lib usr/share "$out/"
    substituteInPlace "$out/share/applications/kimochi-screencast.desktop" \
      --replace-fail /usr/bin/kimochi "$out/bin/kimochi"
    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibraries}
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : ${lib.makeSearchPath "lib/gstreamer-1.0" (map lib.getLib gstPlugins)}
    )
  '';

  passthru.updateScript = updateScript;

  meta = {
    description = "On-screen OCR, pop-up dictionaries and text-hooker overlay for reading Japanese in games and visual novels";
    homepage = "https://github.com/hamstu/kimochi";
    changelog = "https://github.com/hamstu/kimochi/releases/tag/v${version}";
    license = lib.licenses.gpl3Only;
    sourceProvenance = with lib.sourceTypes; [
      binaryNativeCode
      binaryBytecode
    ];
    maintainers = [ ];
    mainProgram = "kimochi";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
})
