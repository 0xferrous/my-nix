# Rakazo self-hosted server (API, worker, web, migrations) and CLI, built
# from the upstream monorepo. The upstream Node package manager layout is
# preserved in the server bundle so Prisma migrations can resolve their own
# Prisma CLI without a package manager at runtime.
{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_12,
  nodejs_24,
  git,
  gzip,
  openssl,
  patchelf,
  xz,
  nix-update-script,
}:

let
  pname = "rakazo";
  version = "0.47.0";
  pnpm = pnpm_12;
  nodejs = nodejs_24;
  nodeArch = if stdenv.hostPlatform.isAarch64 then "arm64" else "x64";
  pnpmWorkspaces = [
    "."
    "@rakazo/api..."
    "@rakazo/worker..."
    "@rakazo/web..."
    "@rakazo/sandbox-supervisor..."
  ];
  pnpmInstallFlags = [
    "--config.supportedArchitectures.os=linux"
    "--config.supportedArchitectures.cpu=${nodeArch}"
    "--config.supportedArchitectures.libc=glibc"
  ];
  serverBundle = "rakazo-server";
  prismaCommit = "d1b3f377ca835d73fd50954a5e22128b9ebdd6b8";
  prismaEngineTarget =
    if stdenv.hostPlatform.isAarch64 then "linux-arm64-openssl-3.0.x" else "debian-openssl-3.0.x";
  prismaSchemaEngine = fetchurl {
    url = "https://binaries.prisma.sh/all_commits/${prismaCommit}/${prismaEngineTarget}/schema-engine.gz";
    hash =
      if stdenv.hostPlatform.isAarch64 then
        "sha256-ruYcI0QqzPFQ07JT07gpwVCF6oEP1pDF84lEzWT5yw4="
      else
        "sha256-WCf1YUkZPwJJsvS4pk5gwwDDEp7WUUutChHDQOHP+tY=";
  };
in
stdenv.mkDerivation (finalAttrs: {
  inherit
    pname
    version
    pnpmWorkspaces
    pnpmInstallFlags
    ;

  src = fetchFromGitHub {
    owner = "elie222";
    repo = "rakazo";
    tag = "v${version}";
    hash = "sha256-ytOyxmwaTQxnWjTMlH7rqYNZGJg+SAJEYJWMA9CMLWM=";
  };

  patches = [ ./rakazo/nix-compat.patch ];

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs)
      pname
      version
      src
      patches
      pnpmWorkspaces
      pnpmInstallFlags
      ;
    pnpm = pnpm;
    fetcherVersion = 5;
    hash = "sha256-var6vnK0XqzAdOIv6aNQRBEz16I9I/QFq8O8BQqFfh0=";
  };

  nativeBuildInputs = [
    nodejs
    pnpmConfigHook
    pnpm
    git
    gzip
    openssl
    patchelf
    xz
  ];

  env = {
    CI = "true";
    CHECKPOINT_DISABLE = "1";
    PRISMA_HIDE_UPDATE_MESSAGE = "1";
    RAKAZO_ALLOW_DEV_SECRETS = "1";
    pnpm_config_pm_on_fail = "ignore";
    pnpm_config_trust_lockfile = "true";
  };

  buildPhase = ''
    runHook preBuild

    # build-server-bundle.mjs uses `git ls-files` to copy workspace package
    # sources while omitting tests. The Nix source tree has no .git metadata,
    # so create a small local index of the patched source.
    git init -q
    git config user.email "nix@example.invalid"
    git config user.name "nix"
    git add -A

    mkdir -p "$TMPDIR/prisma-bin"
    gzip -dc ${prismaSchemaEngine} > "$TMPDIR/prisma-bin/schema-engine"
    chmod +x "$TMPDIR/prisma-bin/schema-engine"
    patchelf \
      --set-interpreter "$(cat ${stdenv.cc}/nix-support/dynamic-linker)" \
      --set-rpath "${
        lib.makeLibraryPath [
          openssl
          (lib.getLib stdenv.cc.cc)
        ]
      }" \
      "$TMPDIR/prisma-bin/schema-engine"
    export PRISMA_SCHEMA_ENGINE_BINARY="$TMPDIR/prisma-bin/schema-engine"
    export PRISMA_MIGRATION_ENGINE_BINARY="$TMPDIR/prisma-bin/schema-engine"

    pnpm --filter @rakazo/db generate
    pnpm --filter @rakazo/web build
    pnpm --filter @rakazo/api build
    pnpm --filter @rakazo/worker build
    pnpm --filter @rakazo/cli build

    node scripts/build-server-bundle.mjs "$TMPDIR/bundle"

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/rakazo" "$out/bin"
    tar -xJf "$TMPDIR"/bundle/rakazo-server-*.tar.xz -C "$TMPDIR"
    cp -a "$TMPDIR/${serverBundle}" "$out/lib/rakazo/server"
    install -d "$out/lib/rakazo/prisma"
    install -m 0755 "$TMPDIR/prisma-bin/schema-engine" \
      "$out/lib/rakazo/prisma/schema-engine"

    # The CLI is a standalone esbuild bundle.
    install -d "$out/lib/rakazo/cli"
    install -m 0755 apps/cli/dist/rakazo.js "$out/lib/rakazo/cli/rakazo.js"
    substituteInPlace "$out/lib/rakazo/cli/rakazo.js" \
      --replace-fail '#!/usr/bin/env node' '#!${nodejs}/bin/node'
    ln -s ../lib/rakazo/cli/rakazo.js "$out/bin/rakazo"

    make_server_wrapper() {
      local name="$1"
      shift
      cat > "$out/bin/$name" <<EOF
    #!/bin/sh
    set -eu
    cd "$out/lib/rakazo/server"
    exec ${nodejs}/bin/node --enable-source-maps "$@" "\$@"
    EOF
      chmod 0755 "$out/bin/$name"
    }

    make_server_wrapper rakazo-api apps/api/dist/index.js
    make_server_wrapper rakazo-worker apps/worker/dist/index.js
    make_server_wrapper rakazo-web apps/web/dist-server/index.js

    cat > "$out/bin/rakazo-migrate" <<EOF
    #!/bin/sh
    set -eu
    cd "$out/lib/rakazo/server"
    export RAKAZO_DB_PACKAGE_DIR="$out/lib/rakazo/server/packages/db"
    export PRISMA_SCHEMA_ENGINE_BINARY="$out/lib/rakazo/prisma/schema-engine"
    export PRISMA_MIGRATION_ENGINE_BINARY="$out/lib/rakazo/prisma/schema-engine"
    exec ${nodejs}/bin/node --enable-source-maps apps/api/dist/cli/migrate-database.js "\$@"
    EOF
    chmod 0755 "$out/bin/rakazo-migrate"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test -x "$out/bin/rakazo"
    test -x "$out/bin/rakazo-api"
    test -x "$out/bin/rakazo-worker"
    test -x "$out/bin/rakazo-web"
    test -x "$out/bin/rakazo-migrate"
    test -f "$out/lib/rakazo/server/packages/db/prisma/migrations/migration_lock.toml"
    test -x "$out/lib/rakazo/prisma/schema-engine"
    "$out/lib/rakazo/prisma/schema-engine" --version >/dev/null
    "$out/bin/rakazo" --help >/dev/null

    # Fail the build here if a server native addon cannot load. Skip optional
    # musl builds as upstream's check-native-addons.sh does.
    (
      cd "$out/lib/rakazo/server"
      find node_modules -type f -name '*.node' ! -path '*musl*' -print0 \
        | xargs -0 ${nodejs}/bin/node -e '
          for (const file of process.argv.slice(1)) require("./" + file);
        '
    )
    runHook postInstallCheck
  '';

  passthru = {
    updateScript = nix-update-script { };
  };

  meta = {
    description = "Self-hosted AI bots with their own memory, routines, apps, and computers";
    longDescription = ''
      Rakazo is an open-source, self-hosted alternative to hosted AI bot
      services. This package contains the self-hosted server roles (API,
      worker, web app, and database migrations) and the command-line client.
    '';
    homepage = "https://github.com/elie222/rakazo";
    changelog = "https://github.com/elie222/rakazo/releases/tag/v${version}";
    license = lib.licenses.asl20;
    sourceProvenance = with lib.sourceTypes; [ fromSource ];
    maintainers = [ ];
    mainProgram = "rakazo";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
})
