{
  lib,
  writeShellApplication,
  nushell,
  xdotool,
  imagemagick,
  coreutils,
  glib,
  gst_all_1,
  pipewire,
}:

let
  gstPluginPath = lib.makeSearchPath "lib/gstreamer-1.0" [
    gst_all_1.gstreamer.out
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    pipewire
  ];
in
writeShellApplication {
  name = "roblox-afk";

  runtimeInputs = [
    nushell
    xdotool
    imagemagick
    coreutils
    (lib.getBin glib)
    (lib.getBin gst_all_1.gstreamer)
    pipewire
  ];

  text = ''
    export GST_PLUGIN_SYSTEM_PATH_1_0="${gstPluginPath}"
    exec ${lib.getExe nushell} --no-config-file ${./roblox-afk.nu} "$@"
  '';

  meta = {
    description = "Send background key holds and capture screenshots of the Roblox/Sober window";
    license = lib.licenses.mit;
    mainProgram = "roblox-afk";
    platforms = lib.platforms.linux;
  };
}
