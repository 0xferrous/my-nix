{
  pkgs,
  lib,
  system,
  myNixInputs,
  ...
}:
with pkgs;
[
  # AMD GPU
  ollama-rocm
  amdgpu_top

  # PrismML's llama.cpp fork with the Vulkan backend (gfx1151 is unsupported
  # by ROCm/vLLM, so this is the go-to engine for local GGUF serving).
  # Binaries: llama-server, llama-cli, llama-bench.
  llama-cpp-prism-vulkan

  # Wayland screen recording
  wf-recorder
  wl-screenrec

  # Background Roblox/Sober keep-alive helper
  roblox-afk

  # Wayland compositors and utilities
  cage
  wofi-pass
  wofi-emoji
  wlr-which-key
  xwayland-satellite
  slurp

  # Rofi-based menus
  myNixInputs.frs-xofi-menus.packages.x86_64-linux.rofi-dfl-dir
  bluetui
  rofi-bluetooth
  rofi-network-manager
  rofi-systemd
  rofi-pulse-select

  # Browsers (hardcoded x86_64-linux in original, keep platform-pinned)
  myNixInputs.zen-browser.packages.x86_64-linux.twilight
  myNixInputs.helium.packages.${system}.default

  # GNOME / GTK
  nwg-displays
  nwg-look
  gnome-font-viewer
  gnome-tweaks
  gnome.gvfs

  # Linux system libraries
  pcsclite

  # EWW widget system
  eww

  # PulseAudio / ALSA
  pulseaudio
  pamixer
  pavucontrol
  pasystray
  playerctl
  brightnessctl

  # Linux networking
  unixtools.ifconfig
  usbutils
  nftables

  # Linux containers and virtualization
  distrobox
  samba
  swtpm
  gvisor

  # Systemd / D-Bus
  libnotify
  libsecret
  showmethekey

  # Man pages
  man-pages-posix
  man-pages

  # Task management (Linux-only AppImage wrapper)
  vicu

  # Rakazo desktop client (Linux AppImage wrapper)
  rakazo-desktop

  # Linux desktop
  emacs-pgtk
  libreoffice-qt6
  fractal
  herdr-app
  herdr-core
  silverbullet-desktop

  # FUSE
  google-drive-ocamlfuse

  # Monitor control
  ddcutil
  ddcui

  # Uncertain macOS support — keeping in linux.nix
  # myNixInputs.agent-box.packages.${system}.portal
  myNixInputs.wifitui.packages.${system}.default
  kero
  # `numr` comes from the overlay, which wraps the upstream flake package
  # (see pkgs/overlay.nix for the layout/check workarounds).
  numr
  railway-wallet
  global-platform-pro
  spacer
  podman
]
