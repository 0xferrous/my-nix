# Pi Roam server/CLI (@earendil-works/pi-roam), built from the pi-mono
# monorepo source at a post-1.11.0 commit. The latest published npm 1.11.0
# predates the --host/pi.json "host" support needed to bind to 0.0.0.0.
{
  fetchFromGitHub,
  fetchurl,
  importNpmLock,
  lib,
  makeWrapper,
  nodejsOverride ? null,
  pkgs,
  rustPlatform,
  stdenv,
}:

let
  rev = "d4b13774a1591bc29129be43abc4f3e03f0ad5fe";
  packageVersion = "1.11.0";
  version = "${packageVersion}-unstable-2026-12-24";

  source = fetchFromGitHub {
    owner = "badlogic";
    repo = "pi-mono";
    inherit rev;
    hash = "sha256-G7Yk9xkJ7IGrxqgRfwfhJ4U8oew0Q62c4JJdwQ2igWQ=";
  };

  npmDeps = importNpmLock { npmRoot = source; };

  # The pinned typed model catalog the checkout hydrates its ignored provider
  # data from before compiling packages/ai offline.
  modelCatalog = fetchurl {
    name = "pi-model-catalog.json";
    url = "https://pi.dev/api/models/revisions/sha256-109c544c66d7ceeec93957d423b614d61b72d4973edd8f45ca67ebeb7c090fb3?types=chat,image,classifier";
    hash = "sha256-EJxUTGbXzu7JOVfUI7YU1hty1Jc+3Y9Fymfr63wJD7M=";
  };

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

  nodejsPackage = if nodejsOverride != null then nodejsOverride else nodejs26Patched;

  # Pi Roam's local execution environment daemon. Only the build host's
  # platform is built (all cross-platform daemons come prebuilt in the npm
  # release); Linux and macOS binaries are statically linked.
  envDaemon = rustPlatform.buildRustPackage {
    pname = "pi-env";
    version = packageVersion;
    src = source;
    cargoRoot = "packages/env/daemon";
    buildAndTestSubdir = "packages/env/daemon";
    cargoLock.lockFile = "${source}/packages/env/daemon/Cargo.lock";
    # The daemon links AWS-LC statically from its vendored source (its .cargo/config.toml sets
    # AWS_LC_SYS_USE_SYSTEM=0); nixpkgs' default system-libs hook would override it and fail.
    dontCargoUseSystemLibs = true;
    doCheck = false;
    meta.mainProgram = "pi-env";
  };

  daemonSystem =
    let
      platform =
        if stdenv.hostPlatform.isDarwin then
          "darwin"
        else if stdenv.hostPlatform.isLinux then
          "linux"
        else
          throw "pi-roam: unsupported platform ${stdenv.hostPlatform.system}";
      arch =
        {
          x86_64 = "x64";
          aarch64 = "arm64";
        }
        .${stdenv.hostPlatform.parsed.cpu.name}
          or (throw "pi-roam: unsupported architecture ${stdenv.hostPlatform.parsed.cpu.name}");
    in
    "${platform}-${arch}";

  workspacePackages = [
    "telemetry"
    "schema"
    "chord"
    "ai"
    "codemode"
    "mcp"
    "durable"
    "env"
  ];
in
stdenv.mkDerivation {
  pname = "pi-roam";
  inherit version;

  src = source;
  inherit npmDeps;

  nativeBuildInputs = [
    nodejsPackage
    importNpmLock.npmConfigHook
    makeWrapper
  ];
  buildInputs = [ nodejsPackage ];

  # esbuild's install script would try to download its platform binary.
  npmRebuildFlags = [ "--ignore-scripts" ];

  buildPhase = ''
    runHook preBuild

    node packages/ai/scripts/hydrate-model-catalog.ts ${modelCatalog}

    for p in ${lib.concatStringsSep " " workspacePackages}; do
      echo "=== building packages/$p"
      pushd "packages/$p"
      if [ "$p" = ai ]; then
        npm run build:offline
      else
        npm run build
      fi
      popd
    done

    echo "=== building apps/roam"
    pushd apps/roam
    npm run build
    popd

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/pi-roam" "$out/bin"
    roamRoot="$out/lib/pi-roam"

    # The Pi Roam package, laid out as in the repository (its dist main bundle
    # resolves its root as the parent of dist/ and loads built-in plugins from
    # plugins/ beside it).
    mkdir -p "$roamRoot/apps/roam" "$roamRoot/apps/roam/src"
    cp apps/roam/package.json apps/roam/README.md "$roamRoot/apps/roam/"
    cp -a apps/roam/dist "$roamRoot/apps/roam/"
    cp -a apps/roam/plugins "$roamRoot/apps/roam/"
    cp -a apps/roam/docs apps/roam/config apps/roam/schemas apps/roam/examples "$roamRoot/apps/roam/"
    cp -a apps/roam/src/api apps/roam/src/app.ts apps/roam/src/web "$roamRoot/apps/roam/src/"
    # Match the npm package's file exclusions to keep tests out of the closure.
    find "$roamRoot/apps/roam/plugins" -type d -name test -prune -exec rm -rf {} +

    # The built workspace packages and their package.json files (resolved via
    # the workspace symlinks in node_modules below).
    for p in ${lib.concatStringsSep " " workspacePackages}; do
      mkdir -p "$roamRoot/packages/$p"
      cp "packages/$p/package.json" "$roamRoot/packages/$p/"
      cp -a "packages/$p/dist" "$roamRoot/packages/$p/"
      if [ -d "packages/$p/node_modules" ]; then
        cp -a "packages/$p/node_modules" "$roamRoot/packages/$p/"
      fi
    done

    # Pi Roam deploys this daemon for local executions and SSH machines.
    mkdir -p "$roamRoot/packages/env/bin/pi-env-${daemonSystem}"
    cp ${envDaemon}/bin/pi-env "$roamRoot/packages/env/bin/pi-env-${daemonSystem}/pi-env"
    chmod 0755 "$roamRoot/packages/env/bin/pi-env-${daemonSystem}/pi-env"

    # Copy the production runtime dependency tree for @earendil-works/pi-roam,
    # preserving paths and the workspace symlinks into packages/.
    runInstallCopy() {
      local path rel
      while IFS= read -r path; do
        case "$path" in
          "$PWD" | "$PWD/apps/roam")
            continue
            ;;
        esac
        rel="''${path#"$PWD"/}"
        case "$rel" in
          /*)
            continue
            ;;
          packages/*)
            # Workspace source trees are copied above; nested node_modules are copied below.
            if [[ "$rel" != packages/*/node_modules/* ]]; then
              continue
            fi
            ;;
        esac
        mkdir -p "$roamRoot/$(dirname "$rel")"
        cp -a "$path" "$roamRoot/$rel"
      done < <(npm ls --omit=dev --all --parseable --workspace @earendil-works/pi-roam)
    }
    runInstallCopy

    makeWrapper ${nodejsPackage}/bin/node "$out/bin/pi-roam" \
      --add-flags "$roamRoot/apps/roam/dist/pi-roam.js"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$("$out/bin/pi-roam" --version)" = "${packageVersion}"
    "$out/bin/pi-roam" --help | grep -q -- "--host"
    test -x "$out/lib/pi-roam/packages/env/bin/pi-env-${daemonSystem}/pi-env"
    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Pi Roam: one Pi per person (server, command, and plugin API)";
    homepage = "https://github.com/earendil-works/pi";
    changelog = "https://github.com/earendil-works/pi/releases";
    license = licenses.mit;
    sourceProvenance = with sourceTypes; [ fromSource ];
    mainProgram = "pi-roam";
    platforms = platforms.linux ++ platforms.darwin;
  };
}
