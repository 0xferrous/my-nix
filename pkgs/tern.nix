{
  lib,
  fetchFromGitHub,
  rustPlatform,
  cmake,
  pkg-config,
  makeWrapper,
  wayland,
  libxkbcommon,
  vulkan-loader,
  libglvnd,
  libxcb,
  webkitgtk_4_1,
}:
let
  src = fetchFromGitHub {
    owner = "stencil-hq";
    repo = "tern";
    rev = "5803524438263d8d76024bfbcf373c4b27eaf4f1";
    hash = "sha256-FvcXS359uVDOYvr7A+14NV8KOGOrR9NmuTuckFKVHQw=";
  };
in
rustPlatform.buildRustPackage {
  pname = "tern";
  version = "0.1.0-unstable-2026-12-20";

  inherit src;

  # `fetchCargoVendor` downloads hundreds of archives concurrently and the
  # crates.io endpoint truncates some responses in this build environment.
  # Import the lockfile directly so Nix fetches each checksummed crate.
  cargoLock = {
    lockFile = "${src}/Cargo.lock";
    outputHashes = {
      "omp-voice-19.8.3" = "sha256-Nw7tX6xW63ughb0j8bWFJIuIqpi9lyLQESN5fuIjdoc=";
    };
  };

  nativeBuildInputs = [
    cmake
    pkg-config
    makeWrapper
  ];

  buildInputs = [
    wayland
    libxkbcommon
    vulkan-loader
    libglvnd
    libxcb
    webkitgtk_4_1
  ];

  cargoBuildFlags = [
    "-p"
    "tern"
    "--bin"
    "tern"
    "--no-default-features"
    "--features"
    "tern/luau-jit,tern/devtools"
  ];

  postInstall = ''
    install -Dm644 LICENSE "$out/share/licenses/tern/LICENSE"
    install -Dm644 THIRD-PARTY-NOTICES.txt "$out/share/licenses/tern/THIRD-PARTY-NOTICES.txt"

    wrapProgram "$out/bin/tern" \
      --prefix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          wayland
          libxkbcommon
          vulkan-loader
          libglvnd
          libxcb
          webkitgtk_4_1
        ]
      }
  '';

  # The repository's test fixtures live on its CDN rather than in the source
  # tree, and `just assets` is required before running the suite.
  doCheck = false;

  meta = {
    description = "Native multiplexing terminal with a workspace wired in";
    homepage = "https://github.com/stencil-hq/tern";
    license = lib.licenses.mit;
    mainProgram = "tern";
    platforms = lib.platforms.linux;
  };
}
