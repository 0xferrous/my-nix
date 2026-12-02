{
  pkgs,
  lib ? pkgs.lib,
  nix-update-script,
}:

let
  version = "0.5.0";

  # The CLI pins `typer>=0.27,<0.29` because its custom commands adjust Typer's
  # vendored Click parser, while this flake's nixpkgs still ships 0.25.1. Bump
  # the pure-Python package locally rather than relaxing that constraint; the
  # dependency set is unchanged between those releases.
  typer = pkgs.python3Packages.typer.overridePythonAttrs (_old: {
    version = "0.27.2";
    src = pkgs.fetchFromGitHub {
      owner = "fastapi";
      repo = "typer";
      tag = "0.27.2";
      hash = "sha256-vBHSJoyIQawkqqhbPJGKzPjBPm42OR/Ref/k6XFJTi8=";
    };
    doCheck = false;
  });

  # `bea` provisions a private venv for the ledger engine on first use
  # (cli/src/cli/engine/manifest.json upstream), which needs network access and
  # then lives outside the Nix store. Point $BEA_ENGINE_PYTHON at a prepared
  # interpreter instead and the CLI skips provisioning entirely, so keep the
  # engine pin list below in sync with the manifest's `requirements`.
  enginePython = pkgs.python3.withPackages (
    ps:
    with ps;
    [
      attrs
      beancount
      beanquery
      ply
      prompt-toolkit
      pydantic
      pyexcel
      python-dateutil
      python-frontmatter
    ]
    ++ [ typer ]
  );
in
pkgs.python3.pkgs.buildPythonApplication {
  pname = "beancount-io";
  inherit version;
  format = "pyproject";

  # PyPI serves this project's sdist only under its normalized name, so the
  # source fetch uses `beancount_io` while the package keeps the display name.
  # Keeping the `mirror://pypi` form (instead of the hashed
  # files.pythonhosted.org URL) is what lets nix-update resolve the release and
  # rewrite both version and hash.
  src = pkgs.fetchPypi {
    pname = "beancount_io";
    inherit version;
    hash = "sha256-3T5vg82BccHABmf0XWg9MvdpfgDjzxIuWVW1Hcx9Gfk=";
  };

  build-system = [ pkgs.python3.pkgs.hatchling ];

  dependencies =
    with pkgs.python3Packages;
    [
      attrs
      httpx
      prompt-toolkit
      pydantic
      pydantic-settings
      python-frontmatter
    ]
    ++ [ typer ];

  nativeBuildInputs = [ pkgs.makeWrapper ];

  # Upstream's sdist ships a custom hatch build hook (scripts/build_hook.py)
  # that force-includes requirements.lock and the bundled `bea_engine`/`fava`
  # sources under cli/_runtime. The installed CLI loads the helper from there,
  # so the sdist build must not be replaced with a plain source build.

  # The test suite provisions an engine with uv and reaches the network.
  doCheck = false;

  postFixup = ''
    wrapProgram $out/bin/bea \
      --set BEA_ENGINE_PYTHON ${enginePython}/bin/python \
      --prefix PATH : ${lib.makeBinPath [ enginePython ]}
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [ "--flake" ];
  };

  meta = with lib; {
    description = "Beancount.io plain-text bookkeeping CLI (bea)";
    homepage = "https://beancount.io";
    # Upstream is MIT with a GPL-2.0-only ledger engine bundled in cli/_runtime.
    license = licenses.mit;
    mainProgram = "bea";
    platforms = platforms.unix;
  };
}
