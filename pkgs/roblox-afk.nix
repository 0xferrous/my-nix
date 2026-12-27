{
  lib,
  writeShellApplication,
  nushell,
  xdotool,
  maim,
  coreutils,
}:

writeShellApplication {
  name = "roblox-afk";

  runtimeInputs = [
    nushell
    xdotool
    maim
    coreutils
  ];

  text = ''
    exec ${lib.getExe nushell} --no-config-file ${./roblox-afk.nu} "$@"
  '';

  meta = {
    description = "Send background key holds and capture screenshots of the Roblox/Sober window";
    license = lib.licenses.mit;
    mainProgram = "roblox-afk";
    platforms = lib.platforms.linux;
  };
}
