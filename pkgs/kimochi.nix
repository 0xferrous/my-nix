# Kimochi (https://github.com/hamstu/kimochi): OCR and text-hooker overlay for
# reading Japanese in games, visual novels and manga.
#
# Not in nixpkgs, but upstream maintains a complete Nix package expression in
# its own flake (`nix/package.nix`). Reuse that expression against a pinned
# release source and this flake's rust-overlay instead of copying its source
# build here. `just update-package kimochi` bumps `version` and `src`; the
# package expression reads the version from Cargo.toml and the npm/Cargo
# lockfiles from the fetched source, so no other hashes need updating.
#
# The upstream expression also builds 32-bit Windows text/voice hook helpers,
# but this flake's nixpkgs pin builds i686 MinGW GCC with the SJLJ exception
# model while Rust's i686-pc-windows-gnu standard library expects DWARF
# unwinding, so those helpers fail to link. Override the helper derivations to
# build only the x64 pair until this flake's nixpkgs moves to a MinGW GCC with
# SJLJ exceptions disabled.
{
  pkgs,
  lib ? pkgs.lib,
  fetchFromGitHub,
  nix-update-script,
  rustOverlay,
}:

let
  pname = "kimochi";
  version = "1.4.0";
  sourceHash = "sha256-dxGrO0hdvPx1SJpZ4xBagSKvgOsA+lCx0uIsKY8uh+E=";

  src = fetchFromGitHub {
    owner = "hamstu";
    repo = "kimochi";
    tag = "v${version}";
    hash = sourceHash;
  };

  # Keep the upstream expression available during cross-system evaluation
  # without forcing the platform-specific fetchFromGitHub derivation.
  evalSrc = builtins.fetchTarball {
    url = "https://github.com/hamstu/kimochi/archive/refs/tags/v${version}.tar.gz";
    sha256 = sourceHash;
  };

  x64 = pkgs.stdenv.hostPlatform.isx86_64;

  rustPkgs = import pkgs.path {
    system = pkgs.stdenv.hostPlatform.system;
    overlays = [ rustOverlay.overlays.default ];
  };
  rust = rustPkgs.rust-bin.stable.latest.default.override {
    targets = lib.optionals x64 [
      "x86_64-pc-windows-gnu"
      "i686-pc-windows-gnu"
    ];
  };

  # Expose cross tools without sourcing their stdenv hooks into the native
  # shell, matching upstream's flake.
  mingw = pkgs.buildEnv {
    name = "kimochi-mingw-tools";
    paths = [
      pkgs.pkgsCross.mingwW64.stdenv.cc
      pkgs.pkgsCross.mingw32.stdenv.cc
    ];
    pathsToLink = [ "/bin" ];
  };

  windowsRustFlags = lib.optionalAttrs x64 {
    CARGO_TARGET_X86_64_PC_WINDOWS_GNU_RUSTFLAGS = "-L native=${pkgs.pkgsCross.mingwW64.windows.pthreads}/lib";
    CARGO_TARGET_I686_PC_WINDOWS_GNU_RUSTFLAGS = lib.concatStringsSep " " [
      "-L native=${pkgs.pkgsCross.mingw32.windows.pthreads}/lib"
      "-L native=${pkgs.pkgsCross.mingw32.windows.mcfgthreads}/lib"
      "-C link-arg=-l:libmcfgthread.a"
      "-C link-arg=-l:libssp.a"
      "-C link-arg=-lmingwex"
      "-C link-arg=-lmsvcrt"
      "-C link-arg=-lkernel32"
      "-C link-arg=-lntdll"
      "-C link-arg=-ladvapi32"
    ];
  };

  buildLibraries = with pkgs; [
    gtk3
    webkitgtk_4_1
    libsoup_3
    openssl
    libayatana-appindicator
    librsvg
    xdotool
    pipewire
    udev
    wayland
    libavif
  ];
  libraries =
    buildLibraries
    ++ (with pkgs; [
      gtk-layer-shell
      stdenv.cc.cc.lib
      gst_all_1.gstreamer
      gst_all_1.gst-plugins-base
      gst_all_1.gst-plugins-good
      gst_all_1.gst-plugins-bad
      gst_all_1.gst-libav
    ]);

  package = import "${evalSrc}/nix/package.nix" {
    inherit
      pkgs
      src
      rust
      mingw
      windowsRustFlags
      buildLibraries
      libraries
      ;
  };

  windowsHelperBuildPhase = crate: ''
    runHook preBuild
    export CARGO_TARGET_DIR="$PWD/target"
    cargo build --offline --locked --release -j "$NIX_BUILD_CORES" \
      --manifest-path ${crate}/Cargo.toml --target x86_64-pc-windows-gnu${
        lib.optionalString (crate == "voicehook") " -p vh-hook"
      }
    runHook postBuild
  '';

  hookd = package.passthru.hookd.overrideAttrs (_old: {
    buildPhase = windowsHelperBuildPhase "hookd";
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      # The x64 helper beside its bcryptprimitives.dll stand-in for Wine before
      # 8.14 (hookd/shim/; scripts/prepare-hookd.mjs).
      cp target/x86_64-pc-windows-gnu/release/kimochi-hookd.exe "$out/kimochi-hookd-x64.exe"
      # No default libraries: the shim imports advapi32 alone, and nixpkgs' MinGW gcc would add
      # mcfgthread, which is not on its library path.
      x86_64-w64-mingw32-gcc -shared -O2 -s -nostartfiles -nodefaultlibs -Wl,--entry,0 -Wl,--kill-at \
        -Wl,--enable-stdcall-fixup -o "$out/bcryptprimitives.dll" \
        hookd/shim/bcryptprimitives.c hookd/shim/bcryptprimitives.def -ladvapi32
      runHook postInstall
    '';
  });

  voicehook = package.passthru.voicehook.overrideAttrs (_old: {
    buildPhase = windowsHelperBuildPhase "voicehook";
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp target/x86_64-pc-windows-gnu/release/vhhook.dll "$out/kimochi-voicehook-x64.dll"
      runHook postInstall
    '';
  });

  oldHookContexts =
    builtins.getContext "${package.passthru.hookd}"
    // builtins.getContext "${package.passthru.voicehook}";

  # Drop only the old helper derivations from a string's context, preserving
  # the rest (frontend, Screen AI worker, OCR sources, ONNX Runtime, ...).
  stripOldHookContext =
    str:
    builtins.appendContext (builtins.unsafeDiscardStringContext str) (
      builtins.removeAttrs (builtins.getContext str) (builtins.attrNames oldHookContexts)
    );

  resourceName =
    (builtins.fromJSON (builtins.readFile "${evalSrc}/src-tauri/tauri.conf.json")).productName;
in
package.overrideAttrs (old: {
  # Point the main build at the x64-only helpers and keep the version/src
  # positions (used by nix-update) pointed at this file rather than the
  # imported upstream expression in the store.
  inherit version;
  src = src;

  preBuild =
    if x64 then
      lib.replaceStrings
        [
          (builtins.unsafeDiscardStringContext "${package.passthru.hookd}")
          (builtins.unsafeDiscardStringContext "${package.passthru.voicehook}")
        ]
        [ "${hookd}" "${voicehook}" ]
        (stripOldHookContext old.preBuild)
    else
      old.preBuild;

  installCheckPhase =
    if x64 then
      lib.replaceStrings
        [
          ''
            test -f "$out/lib/${resourceName}/hookd/x86/kimochi-hookd-x86.exe"
          ''
          ''
            test -f "$out/lib/${resourceName}/hookd/x86/bcryptprimitives.dll"
          ''
          ''
            test -f "$out/lib/${resourceName}/hookd/kimochi-voicehook-x86.dll"
          ''
        ]
        [ "" "" "" ]
        (stripOldHookContext old.installCheckPhase)
    else
      old.installCheckPhase;

  pos = {
    file = toString ./kimochi.nix;
    line = 1;
  };

  passthru =
    (old.passthru or { })
    // lib.optionalAttrs x64 { inherit hookd voicehook; }
    // {
      updateScript = nix-update-script {
        extraArgs = [ "--flake" ];
      };
    };
})
