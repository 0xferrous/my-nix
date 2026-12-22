{
  lib,
  stdenvNoCC,
  fetchurl,
  installShellFiles,
  nodejs-slim,
  bashNonInteractive,
}:

# nixpkgs removed pnpm_9 on 2026-08-03 (EOL 2026-04-30), but bb 0.50.1 and
# 0.43.0 still pin pnpm@9.15.0 lockfiles; pnpm 10 rejects their
# patchedDependencies config with ERR_PNPM_LOCKFILE_CONFIG_MISMATCH. Keep the
# last packaged pnpm 9 locally until those bb versions are gone.
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "pnpm";
  version = "9.15.9";

  src = fetchurl {
    url = "https://registry.npmjs.org/pnpm/-/pnpm-${finalAttrs.version}.tgz";
    hash = "sha256-z4anrXZEBjldQoam0J1zBxFyCsxtk+nc6ax6xNxKKKc=";
  };

  nativeBuildInputs = [
    installShellFiles
    nodejs-slim
  ];
  buildInputs = [
    bashNonInteractive # needed for node-gyp wrapper script
    nodejs-slim
  ];

  postUnpack = ''
    rm -r package/dist/reflink.*node package/dist/vendor
  '';

  installPhase = ''
    runHook preInstall

    install -d $out/{bin,libexec}
    cp -R . $out/libexec/pnpm
    ln -s $out/libexec/pnpm/bin/pnpm.cjs $out/bin/pnpm
    ln -s $out/libexec/pnpm/bin/pnpx.cjs $out/bin/pnpx

    runHook postInstall
  '';

  postInstall = ''
    node $out/bin/pnpm completion bash >pnpm.bash
    node $out/bin/pnpm completion fish >pnpm.fish
    node $out/bin/pnpm completion zsh >pnpm.zsh
    sed -i '1 i#compdef pnpm' pnpm.zsh
    installShellCompletion pnpm.{bash,fish,zsh}
  '';

  passthru = {
    inherit nodejs-slim;
    majorVersion = "9";
  };

  strictDeps = true;
  __structuredAttrs = true;
  dontBuild = true;
  dontConfigure = true;

  meta = {
    description = "Fast, disk space efficient package manager for JavaScript";
    homepage = "https://pnpm.io/";
    changelog = "https://github.com/pnpm/pnpm/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    maintainers = with lib.maintainers; [
      Scrumplex
      gepbird
    ];
    platforms = lib.platforms.all;
    mainProgram = "pnpm";
    knownVulnerabilities = [
      "CVE-2026-48995"
      "CVE-2026-50014"
      "CVE-2026-50015"
      "CVE-2026-50016"
      "CVE-2026-50017"
      "CVE-2026-50573"
      "CVE-2026-55699"
      "CVE-2026-59194"
      "CVE-2026-59195"
      "CVE-2026-59196"
    ];
  };
})
