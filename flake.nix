{
  description = "Public Nix building blocks";

  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://numtide.cachix.org"
      "https://cache.numtide.com"
      "https://noctalia.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    ash = {
      url = "github:0xferrous/ash";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Stable host VM manager, independent from the moving development input.
    ash-stable = {
      url = "github:0xferrous/ash/v0.1.17";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents = {
      url = "github:numtide/llm-agents.nix";
    };
    hermes-agent = {
      url = "github:NousResearch/hermes-agent";
      # Hermes' Nix build requires its newer nixpkgs pin; following this flake's
      # older pin breaks patchelf's upstream patch during the Hermes build.
    };
    # OpenCode source flake; exposes the `opencode-desktop` Electron app built
    # from source (see ./nix/desktop.nix upstream). Pinned to a release tag so
    # desktop builds are reproducible; follows this flake's nixpkgs so the
    # electron_41/bun pins resolve here.
    opencode = {
      url = "github:anomalyco/opencode/v1.18.26";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    libgit2-patched = {
      url = "github:0xferrous/libgit2?ref=fix/read-only-mmap-private";
      flake = false;
    };
    vicinae = {
      url = "github:vicinaehq/vicinae";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    helium = {
      url = "github:amaanq/helium-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    codexbar = {
      url = "github:0xferrous/CodexBar-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    frs-xofi-menus = {
      url = "github:0xferrous/frs-wofi-menus";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nvimpager = {
      url = "github:lucc/nvimpager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Shared Rust toolchain overlay for package inputs that use rust-overlay,
    # so they do not each pin their own (often stale) revision.
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # noogle-cli = {
    #   url = "github:juliamertz/noogle-cli";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };
    numr = {
      url = "github:nasedkinpv/numr";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    wifitui = {
      url = "github:shazow/wifitui";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    multiverse = {
      url = "github:fzakaria/nixpkgs-multiverse";
    };
    agent-box = {
      url = "github:0xferrous/agent-box";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    foundry-stable = {
      url = "github:shazow/foundry.nix/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    foundry-nightly = {
      url = "github:shazow/foundry.nix/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Noctalia shell for the fr desktop configuration.
    # Deliberately NOT following this flake's nixpkgs: Noctalia pins a
    # nixpkgs tarball and publishes Cachix binaries against it, so following
    # would force a local Qt/C++ rebuild of the shell. Track the `cachix`
    # branch (latest commit with prebuilt binaries) for guaranteed cache hits.
    noctalia = {
      url = "github:noctalia-dev/noctalia/cachix";
    };
    noctalia-greeter = {
      url = "github:noctalia-dev/noctalia-greeter";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Upstream niri flake: builds the compositor from the niri repo's latest
    # commit instead of waiting for a nixpkgs release bump. The upstream flake
    # builds from source and publishes no binary cache, so every bump means a
    # Rust rebuild. Upstream dropped its rust-overlay input, so the package now
    # builds against plain nixpkgs' rustc.
    niri = {
      url = "github:niri-wm/niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    voxtype = {
      url = "github:peteonrails/voxtype";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Hex local voice dictation. Upstream ships the Rust package expression,
    # overlay, and Home Manager module (docs/nix.md). Pin a release tag and
    # follow this flake's nixpkgs so Hex builds against the same glibc as the
    # host's Vulkan drivers; otherwise Hex finds no adapter and opens no window.
    # Bump with `nix flake update hex` after upstream tags a release.
    hex = {
      url = "github:anomalyco/hex/v3.0.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    # Sonora music player. Upstream ships the Rust package expression and
    # binary cache; pin a release tag and follow this flake's nixpkgs and shared
    # rust-overlay. Bump with `nix flake update sonora` after a release tag.
    sonora = {
      url = "github:sonorahq/sonora/v0.53.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agent-stuff = {
      url = "github:0xferrous/agent-stuff";
      flake = false;
    };
    hints = {
      url = "github:AlfredoSequeida/hints/0.1.1";
      flake = false;
    };
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ghmd = {
      url = "github:0xferrous/ghmd";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    frs-nvim = {
      url = "path:./pkgs/frs-nvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    kero-src = {
      url = "github:egoist/kero/v2.1.24";
      flake = false;
    };
    # Kero's latest release requires Go 1.27.3 even when consumers pin an
    # older nixpkgs whose go_1_27 is still a release candidate.
    kero-toolchain-nixpkgs = {
      url = "github:nixos/nixpkgs/31ecbaca1bdefa45dffc409f0250bd8039ea0010";
      flake = false;
    };
    # Host-side preview portal (see github:0xferrous/drydock).
    drydock = {
      url = "github:0xferrous/drydock";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      frs-nvim,
      fenix,
      ghmd,
      impermanence,
      multiverse,
      noctalia-greeter,
      nix-index-database,
      home-manager,
      ...
    }:
    let
      defaultSystem = "x86_64-linux";
      imageSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      system = defaultSystem;
      overlay = import ./pkgs/overlay.nix { inherit inputs; };
      lib = inputs.nixpkgs.lib;
      nixpkgsConfig = {
        # Mirror config/agent/nixos.nix: allow only the unfree packages needed
        # by the ChatGPT/Codex desktop app, the closed-source SilverBullet
        # Desktop app, and the Android SDK used for the bb mobile APK.
        allowUnfreePredicate =
          pkg:
          builtins.elem (pkg.pname or "") [
            "codex-desktop"
            "silverbullet-desktop"
            "android-sdk-build-tools"
            "android-sdk-cmdline-tools"
            "cmake"
            "android-sdk-ndk"
            "android-sdk-platform-tools"
            "android-sdk-platforms"
            "android-sdk-tools"
            "build-tools"
            "cmdline-tools"
            "ndk"
            "platform-tools"
            "platforms"
            "tools"
          ];
        # gradle 7.x (needed by tron-wallet-cli-java's shadow-jar plugin) is marked
        # insecure in nixpkgs due to unfixed CVEs; required to build it.
        permittedInsecurePackages = [
          "gradle-7.6.6"
          "pnpm-9.15.9"
        ];
      };
      pkgs = import inputs.nixpkgs {
        inherit system;
        overlays = [ overlay ];
        config = nixpkgsConfig;
      };
      # Package sets for the systems we ship artifacts for. The default
      # `packages` output is x86_64-only; this exposes aarch64 too so
      # nix-update can refresh per-architecture hashes (e.g. hibi's arm64
      # AppImage) via `legacyPackages.aarch64-linux.<attr>`.
      legacyPackages = lib.genAttrs imageSystems (
        targetSystem:
        import inputs.nixpkgs {
          system = targetSystem;
          overlays = [ overlay ];
          config = nixpkgsConfig;
        }
      );
      mkAgentMicrosandboxHome =
        targetSystem:
        let
          targetPkgs =
            if targetSystem == system then
              pkgs
            else
              import inputs.nixpkgs {
                system = targetSystem;
                overlays = [
                  (import ./pkgs/overlay.nix { inherit inputs; })
                ];
              };
        in
        home-manager.lib.homeManagerConfiguration {
          pkgs = targetPkgs;
          extraSpecialArgs = {
            myNixInputs = inputs;
            agentUseAshIntegration = false;
            agentUseProxy = false;
            agentUseBbSource = false;
            bbPackageOverride = inputs.llm-agents.packages.${targetSystem}.bb-app;
            includeOpenCodeDesktop = false;
          };
          modules = [ ./config/agent/home.nix ];
        };
      mkAgentNixos =
        {
          targetSystem,
          microsandbox ? false,
        }:
        inputs.nixpkgs.lib.nixosSystem {
          system = targetSystem;
          specialArgs = {
            myNixInputs = inputs;
            inherit
              fenix
              ghmd
              home-manager
              impermanence
              nix-index-database
              ;
            includeCodexDesktop = false;
          };
          modules = [
            ./config/agent/nixos.nix
          ]
          ++ lib.optional microsandbox ./config/agent/microsandbox.nix
          ++ lib.optional (!microsandbox) ./config/agent/ash.nix;
        };
      mkMicrosandboxPackage =
        targetSystem:
        let
          targetPkgs = import inputs.nixpkgs { system = targetSystem; };
        in
        targetPkgs.callPackage ./pkgs/microsandbox.nix { };
    in
    {
      overlays.default = overlay;

      inherit legacyPackages;

      packages = lib.recursiveUpdate frs-nvim.packages (
        lib.recursiveUpdate
          {
            ${system} = {
              inherit (pkgs)
                fr-frame-summon
                fr-kbd-backlight
                waydroid-size
                dev-essentials
                executor
                git-hunk
                ironclaw
                herdr-app
                herdr-core
                hex
                sonora
                jj-hunk
                google-authenticator-transfer-decode
                oh-my-pi
                opensrc
                nash
                obscura
                pi
                piDev
                abwrap
                activitywatch
                "beancount-io"
                pi-acp
                takopi
                tron-wallet-cli
                tron-wallet-cli-java
                terminal-control
                iroh-ssh
                ssh-tmp
                flake-utils
                gruvbox-gtk-theme
                llama-cpp-prism-rocm
                llama-cpp-prism-vulkan
                codex-desktop
                bb
                bb-connect
                hibi
                lightpanda
                kero
                kimochi
                framesh
                tolaria
                vicu
                silverbullet-desktop
                ;
              "bb-source" = pkgs.bbSource;
              "bb-android" = pkgs."bb-android";
              "bb-android-x86_64" = pkgs."bb-android-x86_64";
              "bb-android-arm64-v8a" = pkgs."bb-android-arm64-v8a";
              opencode-desktop = inputs.opencode.packages.${system}.opencode-desktop;
              "install-bin" = pkgs."install-bin";
              iron-proxy = pkgs.iron-proxy;
            };
          }
          (
            lib.genAttrs imageSystems (
              targetSystem:
              # Reuse the overlay package for the default system: rebuilding it
              # through recursiveUpdate drops the attribute positions that
              # nix-update needs to locate the version and source hashes.
              if targetSystem == system then
                { inherit (pkgs) microsandbox msb; }
              else
                {
                  microsandbox = mkMicrosandboxPackage targetSystem;
                  msb = mkMicrosandboxPackage targetSystem;
                }
            )
          )
      );
      apps = lib.recursiveUpdate frs-nvim.apps {
        ${system} = {
          pi = {
            type = "app";
            program = "${pkgs.pi}/bin/pi";
          };
          piDev = {
            type = "app";
            program = "${pkgs.piDev}/bin/pi";
          };
          abwrap = {
            type = "app";
            program = "${pkgs.abwrap}/bin/abwrap";
          };
          takopi = {
            type = "app";
            program = "${pkgs.takopi}/bin/takopi";
          };
          "install-bin" = {
            type = "app";
            program = "${pkgs."install-bin"}/bin/install-bin";
          };
          google-authenticator-transfer-decode = {
            type = "app";
            program = "${pkgs.google-authenticator-transfer-decode}/bin/google-authenticator-transfer-decode";
          };
          bb = {
            type = "app";
            program = "${pkgs.bb}/bin/bb-desktop";
            meta = pkgs.bb.meta;
          };
          "bb-source" = {
            type = "app";
            program = "${pkgs.bbSource}/bin/bb-desktop";
            meta = pkgs.bbSource.meta;
          };
        };
      };

      formatter.${system} = pkgs.nixfmt-tree;

      lib.makeBbDesktopEntry = import ./lib/makeBbDesktopEntry.nix;
      homeManagerModules = import ./modules/home;
      nixosModules = (import ./modules/nixos) // {
        microsandbox = import ./config/microsandbox/module.nix;
      };
      homeConfigs = {
        fr =
          {
            config,
            lib,
            pkgs,
            ...
          }:
          let
            myNixInputs = inputs // {
              self = self;
            };
          in
          {
            imports = [
              inputs.agent-box.homeManagerModules.default
              (import ./config/fr/home.nix {
                inherit
                  config
                  lib
                  myNixInputs
                  pkgs
                  ;
              })
            ];
            _module.args.myNixInputs = myNixInputs;
          };
      };
      homeConfigurations.agent = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = {
          myNixInputs = inputs;
          # Use the cached llm-agents bb-app server package instead of the
          # source-built Electron desktop. The agent only runs `bb-app
          # --server-bind-host`; the source build was a heavy local pnpm +
          # Electron build with no binary cache. This matches the
          # agent-microsandbox variants below.
          agentUseBbSource = false;
          agentUseAshIntegration = true;
          agentUseProxy = true;
          includeOpenCodeDesktop = true;
          bbPackageOverride = inputs.llm-agents.packages.${system}.bb-app;
        };
        modules = [ ./config/agent/home.nix ];
      };
      homeConfigurations.agent-microsandbox = mkAgentMicrosandboxHome system;
      homeConfigurations.agent-microsandbox-aarch64-linux = mkAgentMicrosandboxHome "aarch64-linux";

      nixosConfigs = {
        fr = {
          imports = [
            (import ./config/fr/nixos.nix {
              inherit
                fenix
                ghmd
                multiverse
                noctalia-greeter
                ;
            })
          ];
          _module.args.myNixInputs = inputs;
          nixpkgs.overlays = [ overlay ];
        };
        agent = {
          imports = [
            ./config/agent/nixos.nix
            ./config/agent/ash.nix
          ];
          _module.args = {
            myNixInputs = inputs;
            inherit
              fenix
              ghmd
              home-manager
              impermanence
              nix-index-database
              ;
          };
        };
        agent-microsandbox = {
          imports = [
            ./config/agent/nixos.nix
            ./config/agent/microsandbox.nix
          ];
          _module.args = {
            myNixInputs = inputs;
            inherit
              fenix
              ghmd
              home-manager
              impermanence
              nix-index-database
              ;
            includeCodexDesktop = false;
          };
        };
        nash = {
          imports = [ ./config/agent/nash.nix ];
          _module.args = {
            myNixInputs = inputs;
            inherit
              fenix
              ghmd
              home-manager
              impermanence
              nix-index-database
              ;
          };
        };
      };

      nixosConfigurations = {
        agent = mkAgentNixos {
          targetSystem = system;
        };

        agent-microsandbox = mkAgentNixos {
          targetSystem = system;
          microsandbox = true;
        };

        agent-microsandbox-aarch64-linux = mkAgentNixos {
          targetSystem = "aarch64-linux";
          microsandbox = true;
        };

        hermes = inputs.nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs.myNixInputs = inputs;
          modules = [
            # fr packages (e.g. lightpanda) via the shared overlay.
            { nixpkgs.overlays = [ overlay ]; }
            ./config/hermes.nix
          ];
        };

        nash = inputs.nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            myNixInputs = inputs;
            inherit
              fenix
              ghmd
              home-manager
              impermanence
              nix-index-database
              ;
            includeCodexDesktop = false;
          };
          modules = [
            ./config/agent/nash.nix
          ];
        };
      };

      devShells.${system}.default = pkgs.mkShell {
        buildInputs = with pkgs; [
          dhall
          dhall-json
          haskellPackages.dhall-toml
        ];
      };
    };
}
