{
  config,
  lib,
  myNixInputs,
  pkgs,
  ...
}:
let
  cfg = config.fr.public;
  systemdSshProxy = pkgs.runCommand "systemd-ssh-proxy-path" { } ''
    mkdir -p "$out/bin"
    ln -s "${pkgs.systemd}/lib/systemd/systemd-ssh-proxy" \
      "$out/bin/systemd-ssh-proxy"
  '';
in
{
  config = lib.mkIf cfg.enable {
    # Avoid browsers selecting DejaVu's monochrome emoji glyphs before the
    # color emoji font. The NixOS default font bundle includes DejaVu, which
    # can make emoji render as empty boxes or text glyphs in Chromium.
    fonts = {
      # Override NixOS's own mkDefault true while still allowing a consuming
      # configuration to provide a normal-priority override.
      enableDefaultPackages = lib.mkOverride 999 false;
      packages = lib.mkDefault (
        with pkgs;
        [
          noto-fonts
          noto-fonts-cjk-sans
          noto-fonts-color-emoji
        ]
      );
      fontconfig.defaultFonts = {
        emoji = lib.mkDefault [ "Noto Color Emoji" ];
        monospace = lib.mkDefault [ "RecMonoCasual Nerd Font" ];
        sansSerif = lib.mkDefault [ "Recursive Sans Casual Static" ];
        serif = lib.mkDefault [ "Noto Serif" ];
      };
    };

    hardware.enableRedistributableFirmware = lib.mkDefault true;

    fr.desktopPortal = {
      enable = lib.mkDefault true;
      desktopName = lib.mkDefault "niri";
      portals = lib.mkDefault (
        with pkgs;
        [
          xdg-desktop-portal-gtk
          xdg-desktop-portal-gnome
        ]
      );
      defaultPortal = lib.mkDefault "gtk";
      interfaceOverrides = lib.mkDefault {
        # niri implements the org.gnome.Shell accelerator methods that
        # xdg-desktop-portal-gnome's GlobalShortcuts backend uses.
        "org.freedesktop.impl.portal.GlobalShortcuts" = "gnome";
        "org.freedesktop.impl.portal.ScreenCast" = "gnome";
        "org.freedesktop.impl.portal.Screenshot" = "gnome";
      };
    };

    fr.ash-vm-network.enable = lib.mkDefault true;

    fr.iron-proxy = {
      enable = lib.mkDefault true;
      # Public CA cert committed next to the module; the matching private key
      # lives on the host at /var/lib/iron-proxy/ca.key. Guests (agent/nash)
      # trust the same cert via security.pki.certificateFiles.
      caCertificate = lib.mkDefault ../../../modules/nixos/iron-proxy-ca.crt;
      # Real secrets are read from this root-only file (e.g.
      # TEST_API_KEY=..., OPENAI_API_KEY=..., ANTHROPIC_API_KEY=...).
      environmentFile = lib.mkDefault "/var/lib/iron-proxy/.env";
      # Test entry: verifies token injection end-to-end against httpbingo.org
      # (httpbin.org has been flaky/503). The guest can then run:
      #   curl -s https://httpbingo.org/headers | jq .headers.Authorization
      # and the audit log will show the "injected" annotation.
      transforms = lib.mkDefault [
        {
          name = "secrets";
          config.secrets = [
            {
              source = {
                type = "env";
                var = "TEST_API_KEY";
              };
              inject = {
                header = "Authorization";
                formatter = "Bearer {{ .Value }}";
              };
              rules = [
                {
                  host = "httpbingo.org";
                }
              ];
            }
            {
              source = {
                type = "env";
                var = "GITHUB_PERSONAL_TOKEN";
              };
              replace = {
                proxy_value = "proxy-gh-personal";
                match_headers = [ "Authorization" ];
              };
              rules = [
                { host = "api.github.com"; }
                { host = "github.com"; }
              ];
            }
            {
              source = {
                type = "env";
                var = "GITHUB_WORK_TOKEN";
              };
              replace = {
                proxy_value = "proxy-gh-work";
                match_headers = [ "Authorization" ];
              };
              rules = [
                { host = "api.github.com"; }
                { host = "github.com"; }
              ];
            }
          ];
        }
      ];
    };

    fr.virtiofs-nix-store = {
      enable = lib.mkDefault true;
    };

    # Ignore short power-button presses because this ThinkPad's ACPI0011 GPIO
    # can emit a false press during lid resume. Preserve logind's explicit
    # long-press power-off action and the firmware emergency hold behavior.
    services.logind.settings.Login = {
      HandlePowerKey = lib.mkDefault "ignore";
      HandlePowerKeyLongPress = lib.mkDefault "poweroff";
    };

    fr.powerManagement = {
      enable = lib.mkDefault true;
      cpu.amdPstate.enable = lib.mkDefault true;
      # ThinkPad AMD ACPI0011/soc_button_array can report false KEY_POWER
      # events after lid/resume when the GPIO uses edge-both IRQs. Keep this
      # enabled for the public fr laptop defaults until the model is covered by
      # the upstream DMI quirk table.
      socButtonArray.useLowLevelIrq = lib.mkDefault true;
      bluetoothKeyboardWake = {
        enable = lib.mkDefault false;
        usbDevices = lib.mkDefault [
          # Internal MediaTek Bluetooth adapter.
          {
            vendorId = "0e8d";
            productId = "e025";
          }
          # Parent Genesys USB hub for the internal Bluetooth adapter.
          {
            vendorId = "05e3";
            productId = "0610";
          }
        ];
      };
    };

    # KDE Connect keeps a Bluetooth discovery client around on this setup, which
    # makes the MediaTek Bluetooth controller's post-suspend state harder to
    # recover from. Keep it disabled unless explicitly overridden elsewhere.
    programs.kdeconnect = {
      enable = lib.mkDefault false;
      package = lib.mkDefault pkgs.kdePackages.kdeconnect-kde;
    };

    hardware.uinput.enable = lib.mkDefault true;

    # Install Ash system-wide so its narrowly scoped polkit action is visible
    # to the system policy authority. Keep the Home Manager CLI on this same
    # Ash input so its helper matches the installed polkit action.
    environment.systemPackages = lib.mkAfter [
      myNixInputs.ash.packages.${pkgs.stdenv.hostPlatform.system}.ash
      # systemd-ssh-proxy lives under lib/systemd, not bin; expose it on PATH
      # for Ash's generated SSH config ProxyCommand lookup.
      systemdSshProxy
      # Provides org.gnome.Settings.GlobalShortcutsProvider, which
      # xdg-desktop-portal-gnome's GlobalShortcuts backend requires to bind
      # shortcuts on niri.
      pkgs.gnome-control-center
    ];

    users.users = lib.mkIf (cfg.user != "") {
      ${cfg.user}.extraGroups = [
        "uinput"
        "users"
      ];
    };

    services.keyd = {
      # Disabled by default: keyd aborts when another uinput service leaks enough
      # virtual devices to exceed its fixed device limit.
      enable = lib.mkDefault false;
      keyboards.default = {
        # Match only the laptop's built-in AT keyboard.
        ids = lib.mkDefault [ "0001:0001:09b4e68d" ];
        settings.main = {
          # The laptop Fn key is exposed as XF86WakeUp/keyd's "wakeup" key.
          # Remap it to a real Shift modifier before niri sees it.
          wakeup = lib.mkDefault "layer(shift)";
          capslock = lib.mkDefault "layer(shift)";
        };
      };
    };

    services.gnome.at-spi2-core.enable = lib.mkDefault true;

    # Luciole's Trash and remote-folder support needs the session GVfs services.
    services.gvfs.enable = lib.mkDefault true;

    programs.niri = {
      enable = lib.mkDefault true;

      # Force the GTK portal for FileChooser. The default Niri module prefers
      # xdg-desktop-portal-gnome via Nautilus, which breaks file dialogs in
      # Helium/Chromium on this setup.
      useNautilus = lib.mkDefault false;
    };

    # Noctalia's lock screen runs inside the user session; use its separate
    # greetd greeter for the login screen and session handoff.
    services.displayManager.noctalia-greeter.enable = lib.mkDefault true;

  };
}
