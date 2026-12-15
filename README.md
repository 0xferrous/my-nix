# my-nix

Public Nix files extracted from my larger setup.

## Table of contents

- [Public building blocks](#public-building-blocks)
- [Layout pattern](#layout-pattern)
- [Overlay & packages](#overlay--packages)
- [Public `fr` config pattern](#public-fr-config-pattern)

## Public building blocks

Current public building blocks include:

- `overlays.default`: overlay exposing the reusable packages under [`pkgs/`](./pkgs/) under their plain names (see [Overlay & packages](#overlay--packages))
- `packages.<system>.*`: the same packages as flake outputs, no overlay required
- [`pkgs/frs-nvim`](./pkgs/frs-nvim/README.md): portable Neovim wrapper config exposed via this repo's flake `packages` and `apps`
- `packages.<system>.pi`: `pi` wrapped with default CLI args plus bundled extensions/theme, and a seeded `ctrl+backspace` kill-word keybinding (merged idempotently into `~/.pi/agent/keybindings.json`)
- `packages.<system>.install-bin`: helper that symlinks a path into `~/bin` using the path basename
- [`docs/pending-changes.md`](./docs/pending-changes.md): rolling WIP / pending-change log
- `nixosModules.virtiofsdNixStore`: socket-activated read-only `/nix/store` sharing via `virtiofsd`
- `homeManagerModules.vcs`: generic reusable Home Manager VCS identity projection module
- `homeManagerModules.direnv`: reusable Home Manager direnv module with configurable Poetry/devenv stdlib helpers
- `homeManagerModules.termfilechooser`: reusable Home Manager module for `xdg-desktop-portal-termfilechooser`
- `homeManagerModules.bb-app`: reusable Home Manager service for the BB server, with configurable package, bind host, and optional Tailscale URL discovery
- `homeManagerModules.beancount-io`: reusable Home Manager module for a scheduled `bea` ledger run (oneshot user unit plus timer), with configurable package, ledger, subcommand, environment, and calendar
- `homeConfigs.fr`: public `fr` Home Manager config intended to be imported from a private configuration
- `nixosConfigs.fr`: public `fr` NixOS config intended to be imported from a private configuration

## Layout pattern

This repo separates generic reusable modules from public `fr` config:

- `modules/home/*`: generic reusable Home Manager modules. These should be broadly useful and contain no personal identity/private host config.
- `modules/nixos/*`: generic reusable NixOS modules.
- `config/fr/home.nix`: public `fr` Home Manager config consumed by private configs.
- `config/fr/nixos.nix`: public `fr` NixOS config consumed by private configs.

Root flake exports them separately:

- `homeManagerModules.vcs` exports `modules/home/vcs.nix`
- `homeManagerModules.direnv` exports `modules/home/programs/direnv.nix`
- `homeManagerModules.termfilechooser` exports `modules/home/termfilechooser.nix`
- `homeManagerModules.bb-app` exports `modules/home/bb-app.nix`
- `homeManagerModules.beancount-io` exports `modules/home/beancount-io.nix`
- `nixosModules.k3sMicrovm` exports `modules/nixos/k3s-microvm.nix`
- `homeConfigs.fr` exports `config/fr/home.nix`
- `nixosConfigs.fr` exports `config/fr/nixos.nix`

Public `fr` config should be gated behind `fr.public.enable` and use `lib.mkDefault` for values that a private repo may override. Generic modules should expose narrowly-scoped options and let users configure upstream Home Manager/NixOS modules directly where possible.

Current public `fr` Home Manager defaults enable the reusable `direnv` module with devenv and Poetry stdlib helpers, plus the reusable `termfilechooser` module with `yazi` running inside `kitty`.

## Overlay & packages

[`pkgs/`](./pkgs/) holds package expressions that are generally useful beyond this repo's own config. They are exposed two ways:

- `overlays.default` — apply the overlay to get every package under its plain name in `pkgs`
- `packages.<system>.*` — the same packages as flake outputs, without applying the overlay

The overlay is built from this flake's inputs (e.g. `pi` wraps the `llm-agents` CLI, `herdr` comes from `llm-agents`, and `hints` pulls in a pinned source), so consume it via the flake output rather than copying the file standalone.

Example — NixOS module:

```nix
{ inputs, ... }: {
  nixpkgs.overlays = [ inputs.my-nix.overlays.default ];
  environment.systemPackages = [ pkgs.git-hunk pkgs.jj-hunk ];
}
```

Example — direct `pkgs` import:

```nix
pkgs = import inputs.nixpkgs {
  system = "x86_64-linux";
  overlays = [ inputs.my-nix.overlays.default ];
};
```

Packages provided by the overlay:

| package | description |
| --- | --- |
| `pi`, `abwrap`, `pi-acp` | `pi` wraps the llm-agents CLI with bundled extensions/theme and AI tooling; `abwrap` launches Nushell—or a directly selected entrypoint such as `pi`, `codex`, or `opencode`—inside Bubblewrap with a per-invocation writable Nix local-overlay store; `pi-acp` is the Agent Client Protocol adapter |
| `activitywatch` | desktop time tracking with activity and window watchers, built from upstream v0.14.1 |
| `beancount-io` | Beancount.io `bea` CLI for plain-text double-entry bookkeeping, built from the upstream PyPI sdist and wrapped with a pinned engine interpreter so it never provisions its own venv (only the CLI is packaged, not the mobile app or web dashboard) |
| `herdr` | agent multiplexer that lives in your terminal |
| `herdr-app` | Herdr desktop app for terminals and coding agents (Linux x86_64 and aarch64), wrapped with its core service |
| `herdr-core` | Herdr's persistent terminal/agent service and `hc` CLI (Linux x86_64 and aarch64) |
| `hex` | Hex local voice dictation (Linux beta); reuses the upstream flake package and keeps it on this flake's nixpkgs so its glibc matches the host's Vulkan drivers (x86_64 Linux only) |
| `sonora` | Sonora native music streaming client for Spotify, Apple Music, YouTube Music, Tidal, Deezer, Jellyfin, Plex, Subsonic, and local files; wraps the official Linux AppImage (x86_64 + arm64) in an FHS env with its desktop entry, icons, and licenses |
| `dev-essentials` | combined package exposing the shared development essentials on one `PATH` |
| `executor` | Executor integration service and CLI, packaged from the upstream Linux release |
| `git-hunk`, `jj-hunk` | non-interactive hunk staging for `git` and `jj` |
| `takopi` | Telegram bridge for Codex, Claude Code, and other agent CLIs |
| `tron-wallet-cli` | agent-first TRON command-line wallet (TypeScript), built from source |
| `tron-wallet-cli-java` | original interactive TRON wallet REPL (Java, Gradle fat jar) |
| `terminal-control` | control, inspect, test, and capture real terminal applications for agents and TUI review |
| `iroh-ssh` | SSH to machines behind NATs and firewalls using Iroh, without port forwarding or VPN setup |
| `ssh-tmp` | SSH with an ephemeral Ed25519 identity, empty configuration, and no agent identities |
| `oh-my-pi` | AI coding agent for the terminal |
| `microsandbox` / `msb` | Prebuilt microsandbox CLI and libkrunfw runtime from the upstream GitHub release (Linux x86_64 and aarch64) |
| `llama-cpp-prism-rocm`, `llama-cpp-prism-vulkan` | PrismML's ROCm/HIP- and Vulkan-enabled llama.cpp fork for Ternary Bonsai GGUF models |
| `ironclaw` | secure personal AI assistant |
| `iron-proxy` | MITM egress proxy with DNS server, secret injection, and audit logging |
| `obscura` | headless browser engine in Rust: V8, real DOM, CDP, stealth |
| `codex-desktop` | ChatGPT/Codex Linux desktop app (preview): closed-source Electron bundle of the Apache-2.0 `codex` CLI; ships as `.deb` from OpenAI's apt repository (versioned pool URL, pinned via `pkgs/codex-desktop-source.nix`), unpacked and patched here (unfree, `--no-sandbox`, Wayland-aware wrapper with X11 fallback) |
| `bb` | bb desktop package with `bb-desktop`, `bb`, and `bb-app` entrypoints; runs the published Linux AppImage through Nix with deterministic Codex/Pi provider paths and Electron-compatible server runtime |
| `bb-connect` | CLI wrapper for launching bb against a remote server with an isolated named profile (`bb-connect --profile NAME URL`) |
| `bb-android-x86_64` / `bb-android-arm64-v8a` | bb Android APK built for x86_64 Waydroid or ARM64 phones; `bb-android` aliases the x86_64 build |
| `tolaria` | Tolaria markdown knowledge-base desktop app (Tauri 2); ships as `.deb` from GitHub releases (pinned via `pkgs/tolaria/source-lock.nix`), unpacked and wrapped here with `nodejs` on PATH for the bundled MCP server |
| `vicu` | Vicu, a keyboard-driven Vikunja desktop task manager; wraps the upstream Linux AppImage (x86_64 + arm64) in an FHS env and installs its desktop entry and icon |
| `hibi` | Hibi local-first Markdown and document editor; wraps the official Linux AppImage (x86_64 + arm64) in an FHS env with its desktop entry, icon, and MIME types |
| `silverbullet-desktop` | SilverBullet Desktop, the closed-source Electron edition of the SilverBullet Markdown PKM app; wraps the official Linux AppImage (x86_64 + arm64) in an FHS env (unfree: free for personal use and education, paid for work) |
| `lightpanda` | Lightpanda headless browser for AI agents and automation (Zig + V8, CDP/WebDriver BiDi server, `fetch`/`serve`/`agent` modes); ships as a prebuilt upstream release binary pinned by version and per-arch hash, since upstream's Nix build compiles Zig 0.17 against a V8 archive |
| `kero` | Kero terminal for coding agents, built from the pinned upstream release with libghostty-vt and Linux desktop integration |
| `kimochi` | Kimochi on-screen OCR, pop-up dictionaries and text-hooker overlay for reading Japanese in games and visual novels; wraps the official Linux `.deb` release (x86_64 + arm64), which bundles the frontend, OCR runtimes and Windows hook helpers |
| `framesh` | Frame Ethereum wallet desktop app, packaged from its pinned Linux AppImage because nixpkgs removed it as unmaintained |
| `hints` | click, scroll, and drag with your keyboard |
| `opensrc` | fetch and cache source code for packages and repos |
| `flake-utils` | synchronize selected flake input locks across local flakes with `sync` and `intersection` subcommands; use `sync --update` to refresh the canonical flake first |
| `gruvbox-gtk-theme` | GTK 3/4 and icon theme based on the Gruvbox color palette, packaged without the obsolete GTK 2 Murrine dependency |
| `google-authenticator-transfer-decode` | decode Google Authenticator transfer QR payloads to standard `otpauth` URIs |
| `fr-frame-summon` | summon the Frame extension via local JSON-RPC WebSocket |
| `fr-kbd-backlight` | Nushell helper for managing keyboard backlight brightness |
| `waydroid-size` | Niri/Waydroid helper with height-fit and quarter-screen-width modes; reserves space for bars |
| `install-bin` | symlink a binary into `~/bin` using the source path basename |
| `ashWrappers` | guest-side wrappers for the Ash Portal |
| `plannotator-pi-extension` | interactive plan and code review extension for Pi |
| `frsNvimPackage` | the [`pkgs/frs-nvim`](./pkgs/frs-nvim/README.md) package |

`abwrap` starts with a clean environment and forwards only terminal/locale metadata by default. Use `--env NAME` for additional variables. A directly selected `pi`, `codex`, or `opencode` entrypoint automatically receives only its own state directory; use `--tool-state TOOL` when launching a tool later from the default Nushell. It also blocks `TIOCSTI` terminal injection and nested user namespaces while retaining native terminal resizing. See the [abwrap documentation](./pkgs/abwrap/README.md) for usage and security details.

`packages.<system>.*` exposes all of the above except the overlay-only entries `herdr`, `ashWrappers`, `hints`, `plannotator-pi-extension`, and `frsNvimPackage`.

The overlay also **overrides** one nixpkgs package: `niri` comes from the upstream [`niri-wm/niri`](https://github.com/niri-wm/niri) flake input rather than nixpkgs' release package, so `programs.niri.package` carries compositor fixes that have not reached a nixpkgs bump yet. Upstream builds from source (version reported as `niri <release> (<short rev>)`) and publishes no binary cache, so every `nix flake update niri` costs a full Rust rebuild — comment the entry out in [`pkgs/overlay.nix`](./pkgs/overlay.nix) to fall back to `pkgs.niri`, which substitutes from `cache.nixos.org`.

Packages that track an upstream release expose `passthru.updateScript`. Refresh one from the repo root with `just update-package <name>` (equivalently `nix-update --flake --use-update-script <name>`; the scripts include `--flake` because released nix-update versions do not yet pass flake mode through to the script). The [`update packages`](./.github/workflows/update-packages.yml) workflow runs every updatable package weekly and builds each bumped package before it lands: a bump that builds is pushed straight to `main`, and a failing build is handed to an agent that repairs the expression and rebuilds. Only a bump that cannot land directly becomes a pull request on the stable `update/<name>` branch — one the agent could not repair (a draft `[needs-human]` PR instead of a failing run), or one whose push was rejected — and a newer release updates that existing PR rather than opening another one. When a bump does not build, [`build-or-autofix.sh`](./.github/scripts/build-or-autofix.sh) hands the build log to `opencode` to repair the package expression and rebuilds, see [the CI notes](./docs/repository-structure.md#self-healing-package-updates). The [`package builds`](./.github/workflows/package-builds.yml) workflow builds the packages a pull request changes, so those PRs carry their own build check; update pull requests get that check from a `workflow_dispatch` the update workflow raises, because GitHub otherwise holds checks on `GITHUB_TOKEN`-created pull requests for manual approval. Multi-architecture packages list their aarch64 packages under `legacyPackages.aarch64-linux`; their update scripts use [`pkgs/update-arch-hash.sh`](./pkgs/update-arch-hash.sh) to refresh the non-host hashes without building on the other architecture.

## Public `fr` config pattern

This repo can export public Home Manager and NixOS config consumed from a private flake.

Current NixOS baseline:

- gates public config behind `fr.public.enable`
- keeps Home Manager baseline minimal for user-level config
- puts `ghmd` in NixOS, not Home Manager
- imports upstream `ghmd.nixosModules.default`
- enables upstream `services.ghmd`
- enables a Caddy vhost for `http://ghmd.localhost`
- serves Rust docs at `http://rustdoc.localhost`
- maps `ghmd.localhost` and `rustdoc.localhost` to `127.0.0.1` with `networking.hosts`
- sets opinionated defaults on upstream `services.ghmd`:
  - `host = "127.0.0.1"`
  - `port = 9000`
  - `theme = "gruvbox"`
  - `rootDir = /home/<user>` derived from `fr.public.user` unless `fr.public.homeDir` overrides it
- imports and enables [`nixpkgs-multiverse`](https://github.com/fzakaria/nixpkgs-multiverse)
  for pinning package versions with `multiverse.pins` in either NixOS or Home Manager

Example private usage:

```nix
{
  inputs.my-nix.url = "github:0xferrous/my-nix";

  outputs = { nixpkgs, home-manager, my-nix, ... }: {
    nixosConfigurations.machine = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        my-nix.nixosConfigs.fr
        {
          fr.public.enable = true;
          fr.public.user = "dmnt";

          # optional private overrides
          fr.public.ghmd.domain = "ghmd.localhost";
          services.ghmd.rootDir = /srv/docs;
        }
      ];
    };

    homeConfigurations.me = home-manager.lib.homeManagerConfiguration {
      pkgs = import nixpkgs { system = "x86_64-linux"; };
      modules = [
        my-nix.homeConfigs.fr
        {
          fr.public.enable = true;
        }
      ];
    };
  };
}
```

Notes:

- Caddy pattern follows NixOS-style `virtualHosts."http://...".extraConfig`
- `ghmd.localhost` resolution comes from `networking.hosts`, not Caddy alone
- ghmd service itself comes from upstream `ghmd` flake NixOS module
- default ghmd content root is `/home/<fr.public.user>` unless `fr.public.homeDir` or `services.ghmd.rootDir` overrides it
- default public URLs are `http://ghmd.localhost` and `http://rustdoc.localhost`
- package pins can be added in the consuming configuration, for example:

  ```nix
  {
    multiverse.pins.ripgrep = "13.0.0";
  }
  ```
