# Quiet (https://quiet.md/): local-first notes and rich-text editor built with
# Rust + GPUI. Upstream is MIT-licensed, but its GPUI fork lives in a vendored
# Zed tree and building it from source is a heavy, patched Rust build. Use the
# official Linux AppImage instead, which bundles both the `quiet_md` GUI and
# the `quiet` command line tool.
#
# Upstream only publishes an x86_64 Linux AppImage (Linux support is marked
# experimental). `just update-package quiet-md` (or the update packages
# workflow) bumps the version and refreshes the hash.
{
  appimageTools,
  fetchurl,
  lib,
  makeWrapper,
  nix-update-script,
  stdenv,
}:

let
  pname = "quiet-md";
  version = "0.2.12";

  platform =
    {
      "x86_64-linux" = {
        hash = "sha256-rqnNRExKgwzn90JYRC4erzyJwmhlXGgjprBZcsKfhfI=";
      };
    }
    .${stdenv.hostPlatform.system}
      or (throw "${pname} is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "https://github.com/s1dashu/quiet-md/releases/download/v${version}/quiet-md-${version}-x86_64.AppImage";
    inherit (platform) hash;
  };

  appimageContents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapAppImage {
  inherit pname version;

  contents = appimageContents;

  nativeBuildInputs = [ makeWrapper ];

  # Expose the release artifact the way appimageTools.wrapType2 does so
  # nix-update can find the version and rewrite the hash from the release URL.
  passthru = {
    inherit src;
    updateScript = nix-update-script {
      extraArgs = [ "--flake" ];
    };
  };

  # Keep the app from treating its immutable store path as a portable
  # AppImage or trying to update itself in place.
  profile = ''
    unset APPIMAGE
  '';

  extraInstallCommands = ''
    # The AppRun launcher only selects the CLI when invoked as `quiet` (which
    # the AppImage runtime does through ARGV0) or with `--cli`.
    makeWrapper "$out/bin/${pname}" "$out/bin/quiet" --add-flags "--cli"

    install -Dm444 ${appimageContents}/usr/share/applications/com.s1dashu.quietmd.desktop \
      $out/share/applications/com.s1dashu.quietmd.desktop
    substituteInPlace $out/share/applications/com.s1dashu.quietmd.desktop \
      --replace-fail "Exec=quiet_md" "Exec=${pname}"

    install -Dm444 ${appimageContents}/usr/share/icons/hicolor/512x512/apps/com.s1dashu.quietmd.png \
      $out/share/icons/hicolor/512x512/apps/com.s1dashu.quietmd.png
  '';

  meta = {
    description = "Fast local-first notes and rich-text editor with a whiteboard, built with Rust and GPUI";
    homepage = "https://quiet.md/";
    downloadPage = "https://github.com/s1dashu/quiet-md/releases";
    changelog = "https://github.com/s1dashu/quiet-md/releases/tag/v${version}";
    license = lib.licenses.mit;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    maintainers = [ ];
    mainProgram = pname;
    platforms = [ "x86_64-linux" ];
  };
}
