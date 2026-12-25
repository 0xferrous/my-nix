# Executor (https://executor.sh): local MCP gateway and tool runner with a CLI,
# local API server, and web UI. Upstream publishes per-platform npm tarballs
# containing a Bun-compiled executable. Use the prebuilt Linux artifacts
# instead of rebuilding the Bun/TypeScript project here.
#
# The Bun payload trailer must stay at EOF, so patch the interpreter in place
# with wrapBuddy rather than autoPatchelfHook/patchelf, which resize the binary
# and make the CLI silently fall back to Bun's own command line.
# `just update-package executor` bumps to npm's `latest` dist-tag (which skips
# the rolling 2.0.0 betas) and refreshes both architecture hashes.
{
  curl,
  fetchurl,
  jq,
  lib,
  makeWrapper,
  nix-update,
  stdenv,
  versionCheckHook,
  wrapBuddy,
  writeShellScript,
}:

let
  pname = "executor";
  version = "1.6.12";

  platform =
    {
      "x86_64-linux" = {
        asset = "linux-x64";
        hash = "sha256-08kn15o8PM5qcD8rUd++TvwHg+Ghpkb9pHBrJ1ARQS0=";
      };
      "aarch64-linux" = {
        asset = "linux-arm64";
        hash = "sha256-w/QNIe4BVSMhByB6NO4Na9u4lpRFazSKQH3OCqPsLkw=";
      };
    }
    .${stdenv.hostPlatform.system}
      or (throw "${pname} is unsupported on ${stdenv.hostPlatform.system}");

  src = fetchurl {
    url = "https://registry.npmjs.org/executor/-/executor-${version}-${platform.asset}.tgz";
    inherit (platform) hash;
  };

  updateScript = writeShellScript "update-${pname}" ''
    set -euo pipefail
    attr="''${UPDATE_NIX_ATTR_PATH:-${pname}}"
    version=$(${lib.getExe curl} -fsSL https://registry.npmjs.org/executor/latest | ${lib.getExe jq} -r .version)
    ${lib.getExe nix-update} --flake --version "$version" "$attr"
    ${stdenv.shell} ${./update-arch-hash.sh} "$attr" aarch64-linux src
  '';
in
stdenv.mkDerivation {
  inherit pname version src;

  sourceRoot = "package";

  nativeBuildInputs = [
    makeWrapper
    wrapBuddy
  ];

  buildInputs = [ stdenv.cc.cc.lib ];

  dontBuild = true;

  # bun --compile binary: its payload trailer must stay at EOF, so nothing may
  # strip or resize it.
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/${pname}
    cp -r . $out/lib/${pname}

    # The .node addons are dlopen'd, so wrapBuddy leaves them alone and they
    # resolve through LD_LIBRARY_PATH.
    makeWrapper $out/lib/${pname}/bin/executor $out/bin/executor \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ stdenv.cc.cc.lib ]}" \
      --run 'export EXECUTOR_DATA_DIR="''${EXECUTOR_DATA_DIR:-$HOME/.local/share/executor}"'

    runHook postInstall
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  versionCheckProgramArg = "--version";

  passthru.updateScript = updateScript;

  meta = {
    description = "Local AI executor with a CLI, local API server, and web UI";
    longDescription = ''
      Executor presents MCP servers, OpenAPI services and scripts to coding
      agents as one tool abstraction. It stores credentials, separates safe and
      unsafe API semantics, and runs tool calls in isolated JavaScript
      sandboxes.
    '';
    homepage = "https://executor.sh";
    changelog = "https://github.com/UsefulSoftwareCo/executor/releases";
    downloadPage = "https://www.npmjs.com/package/executor?activeTab=versions";
    license = lib.licenses.mit;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    maintainers = [ ];
    mainProgram = "executor";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
