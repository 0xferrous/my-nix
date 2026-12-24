# Pi Roam server/CLI (@earendil-works/pi-roam). The npm package ships the
# already-built dist bundles, built-in plugins, schemas, docs, and the pi-env
# daemons; buildNpmPackage only installs it with its production dependencies.
{
  buildNpmPackage,
  fetchurl,
  lib,
  pkgs,
  version ? "1.11.0",
}:

let
  # nixpkgs' nodejs_26 is 26.15.0, which has a critical V8 JSON.parse
  # use-after-free (CVE-2026-143945). Pi Roam refuses to start on it and
  # requires Node >= 26.15.1. Build 26.15.1 from nixpkgs' own Node 26 recipe
  # (without the obsolete pre-26.15.1 histogram patch) so it substitutes from
  # cache.nixos.org.
  nodejs26Patched =
    let
      nodejsSlim = pkgs.nodejs-slim_26.overrideAttrs (old: {
        version = "26.15.1";
        src = fetchurl {
          url = "https://nodejs.org/dist/v26.15.1/node-v26.15.1.tar.xz";
          hash = "sha256-2MVkA//vtlQDNVQesDJho7sQetpvT1eYs5iQ81VW4fc=";
        };
        patches = lib.filter (
          p: !(p ? url && lib.hasInfix "9f57d91e42c7400cf0a5d22ea2aface1e9077531" p.url)
        ) old.patches;
      });
    in
    pkgs.callPackage (pkgs.path + "/pkgs/development/web/nodejs/symlink.nix") {
      nodejs-slim = nodejsSlim;
    };
in
buildNpmPackage rec {
  pname = "pi-roam";
  inherit version;

  src = fetchurl {
    url = "https://registry.npmjs.org/@earendil-works/pi-roam/-/pi-roam-${version}.tgz";
    hash = "sha256-MPdG4nAMxUT6Za9KWVV7WfpUVIbPBEGnvkcFQ4Kue0o=";
  };

  nodejs = nodejs26Patched;

  postPatch = ''
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-cXyDfMA8d8Ie2snZFNQ+vBcM+IvYE0+3yBQ45QZzHBM=";
  npmDepsFetcherVersion = 2;
  makeCacheWritable = true;

  # The npm tarball already contains the built bundles.
  dontNpmBuild = true;
  npmInstallFlags = [ "--omit=dev" ];
  npmPruneFlags = [ "--omit=dev" ];
  npmRebuildFlags = [ "--ignore-scripts" ];

  postInstall = ''
    # pi-env ships prebuilt daemons for every target; keep them executable.
    chmod +x $out/lib/node_modules/@earendil-works/pi-roam/node_modules/@earendil-works/pi-env/bin/*/*
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ pkgs.versionCheckHook ];
  versionCheckProgramArg = "--version";

  meta = with lib; {
    description = "Pi Roam: one Pi per person (server, command, and plugin API)";
    homepage = "https://github.com/earendil-works/pi";
    changelog = "https://github.com/earendil-works/pi/releases";
    license = licenses.mit;
    sourceProvenance = with sourceTypes; [ binaryBytecode ];
    mainProgram = "pi-roam";
    platforms = platforms.linux ++ platforms.darwin;
  };
}
