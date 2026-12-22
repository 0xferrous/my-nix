{
  config,
  lib,
  myNixInputs,
  pkgs,
  ...
}:
let
  frIdentity = {
    name = "0xferrous";
    email = "0xferrous@proton.me";
    signingKey = "9BD4D23DAEEA11D820751C505E0FDEF1192666A9";
  };

  keyboardBacklightDevice = "tpacpi::kbd_backlight";
  keyboardBacklightPackage = pkgs.fr-kbd-backlight.override {
    device = keyboardBacklightDevice;
  };

  voxtypePackage = myNixInputs.voxtype.packages.${pkgs.stdenv.hostPlatform.system}.vulkan;
  voiceRecordToggle = pkgs.writeShellApplication {
    name = "fr-voice-record-toggle";
    runtimeInputs = [
      pkgs.libnotify
      voxtypePackage
    ];
    text = ''
      state=$(voxtype status) || state=idle
      voxtype record toggle
      if [ "$state" = recording ]; then
        notify-send -t 2000 "voice recording stopped"
      else
        notify-send -t 2000 "voice recording started"
      fi
    '';
  };
in
{
  imports = [
    ../../modules/home/symlinks.nix
    ../../modules/home/vcs.nix
    ../../modules/home/executor.nix
    ../../modules/home/termfilechooser.nix
    ../../modules/home/programs/foundry.nix
    ../../modules/home/programs/nushell.nix
    ../../modules/home/programs/pass.nix
    ../../modules/home/programs/direnv.nix
    ../../modules/home/programs/ssh.nix
    ./home/alacritty.nix
    ./home/atuin.nix
    ./home/editorconfig.nix
    ./home/enables.nix
    ./home/fonts.nix
    ./home/gpg.nix
    ./home/gtk.nix
    ./home/desktop-entries.nix
    ./home/noctalia.nix
    ./home/helix.nix
    ./home/herdr-app.nix
    ../../modules/home/programs/herdr-core.nix
    ./home/hunk.nix
    ./home/jujutsu.nix
    ./home/kitty.nix
    ./home/kanshi.nix
    ./home/misc.nix
    ./home/neovim.nix
    ./home/niri.nix
    ./home/packages.nix
    ./home/service-misc.nix
    ./home/rofi.nix
    ./home/starship.nix
    ./home/wofi.nix
    ./home/zed.nix
    myNixInputs.nix-index-database.homeModules.default
    myNixInputs.multiverse.homeManagerModules.default
    myNixInputs.vicinae.homeManagerModules.default
    myNixInputs.noctalia.homeModules.default
    myNixInputs.voxtype.homeManagerModules.default
    myNixInputs.hex.homeManagerModules.default
  ]
  ++ lib.optionals (myNixInputs.drydock ? homeManagerModules) [
    myNixInputs.drydock.homeManagerModules.drydock-portal
    {
      # Run the drydock host portal as a user service. Private defaults (flake,
      # host, input overrides, path map) come from
      # ~/.config/drydock/portal.json so they stay out of this public config.
      services.drydock-portal = {
        enable = true;
        bindAddress = "192.168.127.1";
      };
    }
  ];

  config = {
    # Home Manager sets NIX_XDG_DESKTOP_PORTAL_DIR to the user profile when
    # extra portal backends are configured. Include the system portal
    # backends here too, otherwise ScreenCast/Screenshot descriptors from
    # xdg-desktop-portal-gnome are hidden by the termfilechooser-only path.
    xdg.portal.extraPortals = with pkgs; [
      xdg-desktop-portal-gtk
      xdg-desktop-portal-gnome
    ];
    # This Home Manager selector shadows the system niri-portals.conf, so
    # retain the GlobalShortcuts/ScreenCast/Screenshot mappings here as well.
    xdg.portal.config.niri = {
      default = [
        "gnome"
        "gtk"
      ];
      "org.freedesktop.impl.portal.Access" = [ "gtk" ];
      "org.freedesktop.impl.portal.FileChooser" = [ "termfilechooser" ];
      "org.freedesktop.impl.portal.GlobalShortcuts" = [ "gnome" ];
      "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
      "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
      "org.freedesktop.impl.portal.Screenshot" = [ "gnome" ];
      "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
    };

    # The FR package set includes binary packages with unfree licenses. Keep
    # this as a default so a consuming private config can extend or replace it.
    nixpkgs.config.allowUnfreePredicate = lib.mkDefault (
      pkg:
      builtins.elem (lib.getName pkg) [
        "google-chrome"
        "silverbullet-desktop"
      ]
    );

    nixpkgs.overlays = [
      (import ../../pkgs/overlay.nix {
        inputs = myNixInputs;
      })

    ];

    home.packages = with pkgs; [
      fr-frame-summon
      keyboardBacklightPackage
      voiceRecordToggle
      install-bin
      bindfs
      virtiofsd
      qemu
    ];

    home.sessionPath = [ "${config.home.homeDirectory}/bin" ];

    programs.nushell = {
      package = lib.mkDefault config.multiverse.pinned.nushell;
      extraEnv = ''
        let paths_to_add = [
          $"($env.HOME)/dev/fr/open-source/virtle/result/bin"
          $"($env.HOME)/dev/fr/ash/result/bin"
        ]
        $env.PATH ++= $paths_to_add
      '';
      # Consume the SSH-kitten cwd marker after the standard integrations load.
      extraConfig = lib.mkAfter (builtins.readFile ../shared/nushell/kitty-ssh-cwd.nu);
    };

    fr.pass = {
      enable = true;
      stores = [
        {
          name = "fr";
          store_dir = "${config.home.homeDirectory}/dev/fr/pass";
        }
      ];
    };

    multiverse = {
      enable = true;
      pins.nushell = lib.mkDefault "0.115.1";
    };

    services.executor.enable = true;

    fr.direnv = {
      enable = true;
      layoutDir = {
        enable = true;
        baseDir = "${config.home.homeDirectory}/.cache/direnv/layouts";
      };
      devenv.enable = true;
      poetry.enable = true;
    };

    programs.voxtype = {
      enable = true;
      package = voxtypePackage;
      model.name = "base.en";
      service.enable = true;
      settings = {
        hotkey.enabled = false;
        whisper.language = "en";
        meeting = {
          enabled = true;
          chunk_duration_secs = 30;
          retain_audio = true;
          max_duration_mins = 180;
          audio = {
            mic_device = "default";
            loopback_device = "auto";
            echo_cancel = "auto";
          };
          diarization = {
            enabled = true;
            backend = "simple";
          };
        };
        output = {
          mode = "type";
          fallback_to_clipboard = true;
          notification = {
            on_recording_start = false;
            on_recording_stop = false;
            on_transcription = true;
          };
        };
      };
    };

    # Hex local voice dictation (Linux beta): installed with its systemd user
    # unit, but not autostarted, because voxtype already handles dictation on
    # this host and two listeners would compete for the microphone. Launch Hex
    # on demand with `hex`, or set `autostart = true` to run it with the session.
    programs.hex = {
      enable = true;
      package = pkgs.hex;
    };

    fr.termfilechooser = {
      enable = true;
      desktop = "niri";
      tui.program = "yazi";
      # Shared slim build (see lib/slim-yazi.nix): must resolve to the same
      # derivation as dev-essentials or home-manager buildEnv collides on
      # /bin/yazi.
      tui.package = import ../../lib/slim-yazi.nix { inherit pkgs; };
      terminal.command = [
        "kitty"
        "--title"
        "termfilechooser"
      ];
    };

    fr.ssh = {
      enable = true;
      identities = [
        {
          name = "gh_fr";
          identityFile = "~/.ssh/ferrous.pub";
        }
        {
          name = "tngl_fr";
          hostName = "tangled.org";
          identityFile = "~/.ssh/ferrous.pub";
        }
      ];
    };

    fr.vcs.conditionalIdentities = lib.mkAfter [
      (frIdentity // { repo = "~/dev/fr/"; })
      (frIdentity // { repo = "~/dev/git/0xferrous/"; })
      (frIdentity // { repo = "~/dev/ag/0xferrous/"; })
    ];

    xdg.userDirs.setSessionVariables = true;

    programs.nix-index.enable = true;
  };
}
