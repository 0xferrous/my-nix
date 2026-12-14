{
  buildNpmPackage,
  fetchFromGitHub,
  lib,
  makeWrapper,
  nix-update-script,
  pi,
}:

buildNpmPackage rec {
  pname = "pi-acp";
  version = "0.0.36";

  src = fetchFromGitHub {
    owner = "svkozak";
    repo = "pi-acp";
    rev = "v${version}";
    hash = "sha256-a/96CITPWY0EablzibxhbD3H4QYusWFBbo1nSz0YZKs=";
  };

  npmDepsHash = "sha256-15pACGGJYxTnlfsfsWmKh7gNx5wHyNSWYNXRIfruthw=";

  nativeBuildInputs = [ makeWrapper ];

  passthru.updateScript = nix-update-script {
    extraArgs = [ "--flake" ];
  };

  postInstall = ''
    wrapProgram $out/bin/pi-acp \
      --prefix PATH : ${lib.makeBinPath [ pi ]}
  '';

  meta = {
    description = "Agent Client Protocol adapter for the Pi coding agent";
    homepage = "https://github.com/svkozak/pi-acp";
    license = lib.licenses.mit;
    mainProgram = "pi-acp";
    platforms = lib.platforms.unix;
  };
}
