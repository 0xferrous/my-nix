#!/usr/bin/env nu

# Adjust the default audio sink by the step stored in
# ~/.config/niri/volume-step. Read on every key press so editing the file
# takes effect immediately without reloading niri. Accepts a fraction such as
# 0.01 or a percentage such as 5%; a missing or empty file defaults to 0.01.

def main [
  direction: string # "up" or "down"
] {
  if ($direction != "up" and $direction != "down") {
    error make { msg: $"invalid direction '($direction)'; expected up or down" }
  }

  let config_home = ($env.XDG_CONFIG_HOME? | default ($env.HOME | path join ".config"))
  let step_file = ($config_home | path join "niri" "volume-step")
  let configured = if ($step_file | path exists) {
    open --raw $step_file | str trim
  } else {
    ""
  }
  let step = if ($configured | is-empty) { "0.01" } else { $configured }
  let adjustment = if $direction == "up" { $"($step)+" } else { $"($step)-" }

  ^wpctl set-volume "@DEFAULT_AUDIO_SINK@" $adjustment
}
