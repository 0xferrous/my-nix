{
  inputs,
}:
final: prev:
let
  targetSystem = final.stdenv.hostPlatform.system;
  # Use Fenix's latest nightly components: rust-overlay is not installed into
  # this overlay's package set, and the locked release predates Tern's exact
  # date. Keep the build toolchain small by excluding docs and analysis tools.
  ternRustToolchain = inputs.fenix.packages.${targetSystem}.latest;
  ternRustPlatform = final.makeRustPlatform {
    inherit (ternRustToolchain) cargo rustc;
  };
  activitywatchSource = final.fetchFromGitHub {
    owner = "ActivityWatch";
    repo = "activitywatch";
    tag = "v0.14.1";
    hash = "sha256-Euom8p8pdwPRX7C4FuUZYp+6mhFaWIeGcVR4xOi+zXE=";
    fetchSubmodules = true;
  };
  activitywatchBase = final.qt6Packages.callPackage (
    inputs.nixpkgs + "/pkgs/applications/office/activitywatch"
  ) { };
  activitywatchWebui = activitywatchBase.aw-webui.overrideAttrs (old: {
    version = "0.14.1";
    src = "${activitywatchSource}/aw-server-rust/aw-webui";
    npmDeps = final.fetchNpmDeps {
      name = "aw-webui-0.14.1-npm-deps";
      src = "${activitywatchSource}/aw-server-rust/aw-webui";
      hash = "sha256-8/eM6t9bOdqXkCTgqF4tcDwnTXdcq1jPL6Wayijt+is=";
    };
    patches = [
      (final.replaceVars (inputs.nixpkgs + "/pkgs/applications/office/activitywatch/commit-hash.patch") {
        commit_hash = "v0.14.1";
      })
    ];
    doCheck = false;
  });
  activitywatchServer = activitywatchBase.aw-server-rust.overrideAttrs (old: {
    version = "0.14.1";
    src = "${activitywatchSource}/aw-server-rust";
    cargoDeps = final.rustPlatform.fetchCargoVendor {
      pname = "aw-server-rust";
      version = "0.14.1";
      src = "${activitywatchSource}/aw-server-rust";
      hash = "sha256-x6Qp8nW3EbQbeVPrvV1UQdKMkU83qachrtNOGh30HWw=";
    };
    patches = [ ];
    postPatch = ''
      substituteInPlace aw-server/src/version.rs \
        --replace-fail 'format!("v{} (rust)", VERSION.unwrap_or("(unknown)"))' \
        'String::from("v0.14.1 (rust)")'
    '';
    cargoBuildFlags = [
      "-p"
      "aw-server"
    ];
    cargoTestFlags = [
      "-p"
      "aw-server"
    ];
    env = (old.env or { }) // {
      AW_WEBUI_DIR = activitywatchWebui;
    };
  });
  activitywatchPackage =
    final.callPackage (inputs.nixpkgs + "/pkgs/by-name/ac/activitywatch/package.nix")
      {
        aw-server-rust = activitywatchServer;
        aw-qt = activitywatchBase.aw-qt;
        aw-notify = activitywatchBase.aw-notify;
        aw-watcher-afk = activitywatchBase.aw-watcher-afk;
        aw-watcher-window = activitywatchBase.aw-watcher-window;
      };
  # Ternary Bonsai 2 uses PrismML's PTQ1_0/PQ2_0 GGUF formats, which are not
  # understood by stock llama.cpp yet. Keep the fork pinned to a known PrismML
  # tag until those formats land upstream.
  prismLlamaCpp =
    backend:
    let
      base =
        if backend == "rocm" then
          prev.llama-cpp.override { rocmSupport = true; }
        else
          prev.llama-cpp.override { vulkanSupport = true; };
    in
    base.overrideAttrs (old: {
      pname = "llama-cpp-prism";
      version = "10743";
      src = final.fetchFromGitHub {
        owner = "PrismML-Eng";
        repo = "llama.cpp";
        tag = "prism-b10743-adfffbe";
        hash = "sha256-SNBAC+dNTwQxpGmKyG7i/8eqCNg6985DXtqGbzWgwFA=";
      };
      npmDepsHash = "sha256-2Q7XhaLAArmviOLdQsNbYTfdyDE5pW9lR26cRHEVl9k=";
      preConfigure = ''
        prependToVar cmakeFlags "-DLLAMA_BUILD_COMMIT:STRING=adfffbe"
        pushd ${old.npmRoot}
        LLAMA_BUILD_NUMBER=10743 npm run build
        popd
      '';
      # PrismML's fork retains tests that reference removed ggml graph APIs
      # (ggml_graph_plan/ggml_graph_compute), so the test target fails to link.
      # This package is consumed for inference, not for its test suite.
      cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DLLAMA_BUILD_TESTS:BOOL=FALSE" ];
      doCheck = false;
      # This fork is pinned to a PrismML tag; do not let the dynamic package
      # updater inherit llama.cpp's upstream update script.
      passthru = (old.passthru or { }) // {
        updateScript = null;
      };
      meta = old.meta // {
        description = "PrismML llama.cpp fork with ternary Bonsai GGUF support";
        homepage = "https://github.com/PrismML-Eng/llama.cpp";
      };
    });
in
{
  activitywatch = activitywatchPackage;
  tern = final.callPackage ./tern.nix { rustPlatform = ternRustPlatform; };
  pnpm_9 = final.callPackage ./pnpm_9.nix { };
  # Plain-text bookkeeping CLI from beancount.io; the mobile app and web
  # dashboard are not packaged, only the `bea` command.
  "beancount-io" = final.callPackage ./beancount-io.nix { };
  herdr = inputs.llm-agents.packages.${targetSystem}.herdr;
  herdr-core = inputs.llm-agents.packages.${targetSystem}.herdr-core;
  herdr-app = inputs.llm-agents.packages.${targetSystem}.herdr-app;
  sonora = final.callPackage ./sonora.nix { };

  # Hex local voice dictation: upstream maintains the Rust package expression,
  # so reuse it instead of copying it here. Upstream packages x86_64-linux only.
  # Reuse the upstream flake package output so it substitutes from the
  # Noctalia binary cache instead of rebuilding against this flake's nixpkgs.
  luciole = inputs.luciole.packages.${targetSystem}.default;
  hex =
    if targetSystem == "x86_64-linux" then
      inputs.hex.packages.${targetSystem}.default
    else
      final.writeShellScriptBin "hex" ''
        echo "hex is packaged for x86_64-linux only" >&2
        exit 1
      '';

  ashWrappers = import ./ash-portal-wrappers.nix {
    inherit (final) lib runCommand symlinkJoin;
    ashPackage = inputs.ash.packages.${targetSystem}.all or inputs.ash.packages.${targetSystem}.ash;
  };
  fr-frame-summon = final.callPackage ./frame-summon.nix { };
  fr-kbd-backlight = final.callPackage ./keyboard-backlight.nix { };
  waydroid-size = final.callPackage ./waydroid-size.nix { };
  roblox-afk = final.callPackage ./roblox-afk.nix { };
  git-hunk = final.callPackage ./git-hunk.nix { };
  ironclaw = inputs.llm-agents.packages.${targetSystem}.ironclaw;
  iron-proxy = final.callPackage ./iron-proxy.nix { };
  ssh-tmp = final.callPackage ./ssh-tmp.nix { };
  jj-hunk = final.callPackage ./jj-hunk.nix { };
  rofi-pass-wayland = final.callPackage ./rofi-pass-wayland.nix { };
  bb = final.callPackage ./bb/appimage.nix {
    codex = inputs.llm-agents.packages.${targetSystem}.codex;
    pi = final.pi;
  };
  bb-connect = final.callPackage ./bb-connect.nix {
    bbPackage = final.bb;
  };
  # Keep the Electron/Node build in the target-native package set so its
  # native-module closure can use the target's binary cache.
  bbSource = final.callPackage ./bb/source.nix {
    codex = inputs.llm-agents.packages.${targetSystem}.codex;
    # BB 0.50.1 pins better-sqlite3 12.11.1, which does not compile
    # against the Electron 45 V8 headers. Electron 43 is a non-insecure
    # compatible target in this nixpkgs revision.
    electron = final.electron_43;
    pi = final.pi;
  };
  "bb-android-x86_64" = final.callPackage ./bb/android.nix {
    androidAbi = "x86_64";
  };
  "bb-android-arm64-v8a" = final.callPackage ./bb/android.nix {
    androidAbi = "arm64-v8a";
  };
  # Keep the original name as the Waydroid-compatible default.
  "bb-android" = final."bb-android-x86_64";
  tolaria = final.callPackage ./tolaria/source.nix { };
  vicu = final.callPackage ./vicu.nix { };
  vicu-mobile = final.callPackage ./vicu-mobile.nix { };
  hibi = final.callPackage ./hibi.nix { };
  quiet-md = final.callPackage ./quiet-md.nix { };
  rakazo = final.callPackage ./rakazo.nix { };
  rakazo-desktop = final.callPackage ./rakazo-desktop.nix { };
  # Closed-source Electron edition of SilverBullet (unfree: free for personal
  # use, paid for work); wraps the official Linux AppImage.
  silverbullet-desktop = final.callPackage ./silverbullet-desktop.nix { };
  lightpanda = final.callPackage ./lightpanda.nix { };
  # Upstream Lightpanda Agent Skills: the `lightpanda` skill at the repo root
  # plus its `pandascript` companion. Linked into ~/.agents/skills by
  # `fr.skills`. Bump the rev and hash together (nix flake prefetch
  # github:lightpanda-io/agent-skill).
  lightpanda-skills = final.fetchFromGitHub {
    owner = "lightpanda-io";
    repo = "agent-skill";
    rev = "387702e5b8d5034037a6a1ca7c41a727232e7cd4";
    hash = "sha256-4V6xBDlg01QWT2m1iT0OR4bSY37hfx1MOzxwN67VBJA=";
  };
  kimochi = final.callPackage ./kimochi.nix { };
  kero = final.callPackage ./kero.nix {
    source = inputs.kero-src;
    go_1_27 =
      (import inputs.kero-toolchain-nixpkgs {
        system = final.stdenv.hostPlatform.system;
      }).go_1_27;
  };
  # nixpkgs removed Framesh as unmaintained; retain the pinned AppImage package.
  framesh = final.callPackage ./framesh.nix { };
  dev-essentials = final.callPackage ./dev-essentials.nix {
    AIPackages = inputs.llm-agents.packages.${targetSystem};
  };
  executor = final.callPackage ./executor.nix {
    wrapBuddy = inputs.llm-agents.packages.${targetSystem}.wrapBuddy;
  };
  obscura = final.callPackage ./obscura/package.nix { };
  nash = final.callPackage ./nash.nix { };
  google-authenticator-transfer-decode =
    final.callPackage ./google-authenticator-transfer-decode.nix
      { };
  takopi = final.callPackage ./takopi.nix { };
  tron-wallet-cli = final.callPackage ./tron-wallet-cli { };
  tron-wallet-cli-java = final.callPackage ./tron-wallet-cli/java.nix { };
  terminal-control = final.callPackage ./terminal-control.nix { };
  hints = final.callPackage ./hints.nix {
    source = inputs.hints;
    atspi2Core = final."at-spi2-core";
    gtkLayerShell = final."gtk-layer-shell";
  };
  "install-bin" = final.callPackage ./install-bin.nix { };
  flake-utils = final.callPackage ./flake-utils.nix { };
  plannotator-pi-extension = final.callPackage ./plannotator-pi-extension.nix { };
  # Select packages from the platform being evaluated.
  pi = final.callPackage ./pi.nix {
    piPackage = inputs.llm-agents.packages.${targetSystem}.pi;
    agentStuffSrc = inputs."agent-stuff";
    gitHunk = final.git-hunk;
    jjHunk = final.jj-hunk;
    # Bundle the drydock skill so agents can preview OS config changes.
    drydockSkill = if inputs ? drydock then "${inputs.drydock}/skills/drydock" else null;
    plannotatorPiExtension =
      if targetSystem == "x86_64-linux" then final.plannotator-pi-extension else null;
  };
  piDev = final.pi.override {
    agentStuffPath = "~/dev/fr/agent-stuff";
  };
  # Prefer the target-native package so the wrapper's runtime closure can
  # substitute from the target's binary cache.
  abwrap = final.callPackage ./abwrap/package.nix {
    AIPackages = inputs.llm-agents.packages.${targetSystem};
    codex = inputs.llm-agents.packages.${targetSystem}.codex;
    opencode = inputs.llm-agents.packages.${targetSystem}.opencode;
  };
  pi-acp = inputs.llm-agents.packages.${targetSystem}.pi-acp;
  pi-roam = final.callPackage ./pi-roam/package.nix { };
  # Use llm-agents.nix's pinned nixpkgs for zoxide: the corresponding
  # aarch64-linux and x86_64-linux outputs are available from cache.nixos.org,
  # while this flake's newer nixpkgs pin is not.
  zoxide = inputs.llm-agents.inputs.nixpkgs.legacyPackages.${targetSystem}.zoxide;

  # numr >= 0.8.0 moved its flake outputs to `numr.<system>.packages` instead
  # of the conventional `numr.packages.<system>`, and its new unit tests build
  # reqwest clients, which fail in the Nix sandbox without a CA bundle. Point
  # them at nixpkgs' cacert so the upstream test suite still runs.
  numr = inputs.numr.${targetSystem}.packages.default.overrideAttrs (old: {
    # aws-lc-sys otherwise receives AWS_LC_SYS_USE_SYSTEM=1 in this build
    # environment, but no system AWS-LC is provided. Force its bundled source
    # build instead of requiring an unavailable system installation.
    AWS_LC_SYS_USE_SYSTEM = "0";
    AWS_LC_SYS_USE_SYSTEM_x86_64_unknown_linux_gnu = "0";
    preBuild = (old.preBuild or "") + ''
      unset AWS_LC_SYS_SYSTEM_DIR AWS_LC_SYS_SYSTEM_DIR_x86_64_unknown_linux_gnu
      export AWS_LC_SYS_USE_SYSTEM=0
      export AWS_LC_SYS_USE_SYSTEM_x86_64_unknown_linux_gnu=0
    '';
    nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [ final.cacert ];
    preCheck = (old.preCheck or "") + ''
      export SSL_CERT_FILE=${final.cacert}/etc/ssl/certs/ca-bundle.crt
    '';
  });

  microsandbox = final.callPackage ./microsandbox.nix { };
  # Vicinae uses gcc15Stdenv, while its bundled Numen input otherwise builds
  # with the default GCC. Rebuild Numen with the same stdenv to avoid a
  # libstdc++ std::format ABI mismatch at the Vicinae link step.
  vicinae =
    let
      vicinaeOverlay = inputs.vicinae.overlays.default final prev;
      numen = inputs.vicinae.inputs.numen.packages.${targetSystem}.numen.override {
        stdenv = final.gcc15Stdenv;
        withRepl = false;
      };
    in
    vicinaeOverlay.vicinae.override { inherit numen; };
  llama-cpp-prism-rocm = prismLlamaCpp "rocm";
  llama-cpp-prism-vulkan = prismLlamaCpp "vulkan";
  # Short alias matching the upstream executable name.
  msb = final.microsandbox;
  # Replace nixpkgs' release package with the upstream repo flake's build so
  # `programs.niri.package` picks up compositor fixes between nixpkgs bumps.
  # Use upstream's own overlay so niri is `callPackage`d against this flake's
  # `final` pkgs (including the overlays applied here) instead of upstream's
  # separate nixpkgs instance. Upstream builds from source with
  # `version = shortRev` and publishes no binary cache, so every
  # `nix flake update niri` costs a full Rust rebuild. Drop this entry to fall
  # back to `pkgs.niri` from nixpkgs, which is substituted from
  # cache.nixos.org.
  niri = (inputs.niri.overlays.default final prev).niri;
  frsNvimPackage = inputs.frs-nvim.packages.${targetSystem}.default;
}
