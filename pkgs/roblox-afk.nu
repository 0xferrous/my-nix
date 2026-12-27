#!/usr/bin/env nu

# Background Roblox/Sober keep-alive helper.
#
# Sends a held Left/Right arrow key to the specific Sober X11 window and saves
# a timestamped screenshot of that window. It deliberately addresses the X11
# window directly (XSendEvent) and screenshots it without focusing it, touching
# the clipboard, or showing a notification.

def current-time [] {
  ^date "+%Y-%m-%d %H:%M:%S" | str trim
}

def file-timestamp [] {
  ^date "+%Y-%m-%d_%H-%M-%S" | str trim
}

def error-text [err: any] {
  let msg = ($err | get -o msg)
  if $msg != null { $msg | into string } else { $err | to nuon }
}

def write-log [log_file: string, level: string, message: string] {
  let line = $"(current-time) [($level)] ($message)"
  print $line
  try {
    $"($line)\n" | save --append $log_file
  } catch {|err|
    print --stderr $"failed to append log line to ($log_file): (error-text $err)"
  }
}

def split-lines [text: string] {
  $text
  | lines
  | each {|line| $line | str trim }
  | where {|line| not ($line | is-empty) }
}

def extract-object-path [text: string] {
  let rows = ($text | parse -r "(?P<path>/org/gnome/Mutter/ScreenCast/[A-Za-z0-9/]+)")
  if ($rows | length) == 0 {
    error make { msg: $"could not find a D-Bus object path in gdbus output: ($text)" }
  }
  $rows | last | get path
}

def find-niri-target [pattern: string] {
  let result = (^niri msg --json windows | complete)
  if $result.exit_code != 0 {
    error make { msg: $"niri IPC failed: ($result.stderr | str trim)" }
  }
  let windows = ($result.stdout | from json)
  let app_matches = ($windows | where {|w|
    let app_id = ((($w | get -o app_id) | default "") | into string)
    ($app_id | is-not-empty) and ($app_id =~ $pattern)
  })
  let title_matches = ($windows | where {|w|
    let app_id = ((($w | get -o app_id) | default "") | into string)
    let title = ((($w | get -o title) | default "") | into string)
    ($app_id | is-empty) and ($title =~ $pattern)
  })
  let candidates = if ($app_matches | length) > 0 { $app_matches } else { $title_matches }
  if ($candidates | length) == 0 {
    return null
  }
  let sorted = ($candidates | sort-by --reverse {|w|
    let is_focused = (($w | get -o is_focused) | default false)
    let layout = (($w | get -o layout) | default {})
    let tile_size = (($layout | get -o tile_size) | default [0 0])
    let width = ($tile_size | get 0)
    let height = ($tile_size | get 1)
    let area = ($width * $height)
    if $is_focused { $area * 2 } else { $area }
  })
  $sorted | first
}

def get-window-geometry [xid: string] {
  let result = (^xdotool getwindowgeometry --shell $xid | complete)
  if $result.exit_code != 0 {
    return null
  }
  let lines = ($result.stdout | lines)
  let get_value = {|name: string|
    let prefix = $"($name)="
    let line = ($lines | where {|l| $l | str starts-with $prefix } | first | default "")
    if ($line | is-empty) { 0 } else { ($line | str replace $prefix "") | into int }
  }
  {
    id: $xid
    x: (do $get_value "X")
    y: (do $get_value "Y")
    width: (do $get_value "WIDTH")
    height: (do $get_value "HEIGHT")
  }
}

def resolve-x11-window [niri_window: record, xid_override: any] {
  if $xid_override != null and not ($xid_override | is-empty) {
    let geometry = (get-window-geometry $xid_override)
    if $geometry == null {
      return {
        ok: false
        error: $"specified X11 window ($xid_override) is not reachable through X11"
      }
    }
    return {
      ok: true
      xid: $xid_override
      geometry: $geometry
      candidates: 1
    }
  }

  let pid = (($niri_window | get -o pid) | default null)
  let app_id = ((($niri_window | get -o app_id) | default "") | into string)
  mut ids: list<string> = []

  if $pid != null {
    let result = (^xdotool search --onlyvisible --pid ($pid | into string) | complete)
    if $result.exit_code == 0 {
      $ids = ($ids | append (split-lines $result.stdout))
    }
  }

  if ($app_id | is-not-empty) {
    let by_class = (^xdotool search --onlyvisible --class $app_id | complete)
    if $by_class.exit_code == 0 {
      $ids = ($ids | append (split-lines $by_class.stdout))
    }
    let by_classname = (^xdotool search --onlyvisible --classname $app_id | complete)
    if $by_classname.exit_code == 0 {
      $ids = ($ids | append (split-lines $by_classname.stdout))
    }
  }

  if ($ids | is-empty) {
    let by_name = (^xdotool search --onlyvisible --class "[Ss]ober|[Rr]oblox" | complete)
    if $by_name.exit_code == 0 {
      $ids = ($ids | append (split-lines $by_name.stdout))
    }
  }

  let unique_ids = ($ids | uniq)
  mut geometries: list<record> = []
  for id in $unique_ids {
    let geometry = (get-window-geometry $id)
    if $geometry != null and $geometry.width >= 64 and $geometry.height >= 64 {
      $geometries = ($geometries | append $geometry)
    }
  }

  if ($geometries | length) == 0 {
    return {
      ok: false
      error: "no visible X11 window found for the matched Niri window"
      hint: "Sober is likely running Wayland-native; force XWayland with: flatpak override --user --nosocket=wayland --socket=x11 --env=SDL_VIDEODRIVER=x11 --env=GDK_BACKEND=x11 org.vinegarhq.Sober (then restart Sober)"
    }
  }

  let sorted = ($geometries | sort-by --reverse {|g| $g.width * $g.height })
  let chosen = ($sorted | first)
  {
    ok: true
    xid: $chosen.id
    geometry: $chosen
    candidates: ($geometries | length)
  }
}

def hold-key [xid: string, key: string, seconds: float, input_mode: string] {
  let shell_script = if $input_mode == "xsend" {
    r#'
    xdotool keydown --window "$1" "$2" || exit 1
    trap 'xdotool keyup --window "$1" "$2" >/dev/null 2>&1 || true' EXIT INT TERM HUP
    sleep "$3"
    xdotool keyup --window "$1" "$2"
  '#
  } else {
    r#'
    target="$1"
    key="$2"
    seconds="$3"
    prev="$(xdotool getwindowfocus 2>/dev/null || true)"

    cleanup() {
      xdotool keyup "$key" >/dev/null 2>&1 || true
      if [ -n "$prev" ] && [ "$prev" != "0" ] && [ "$prev" != "$target" ]; then
        xdotool windowfocus "$prev" >/dev/null 2>&1 || true
      fi
    }
    trap cleanup EXIT
    trap 'exit 130' INT TERM HUP

    timeout 3 xdotool windowfocus --sync "$target" || exit 1
    focused="$(xdotool getwindowfocus 2>/dev/null || true)"
    if [ "$focused" != "$target" ]; then
      echo "failed to focus target X11 window (wanted $target, got ${focused:-none})" >&2
      exit 1
    fi
    sleep 0.1
    xdotool keydown "$key" || exit 1
    sleep "$seconds"
    xdotool keyup "$key" || exit 1
  '#
  }
  let result = (^sh -c $shell_script sh $xid $key ($seconds | into string) | complete)
  if $result.exit_code == 0 {
    { ok: true }
  } else {
    {
      ok: false
      error: $"xdotool failed with exit code ($result.exit_code): ($result.stderr | str trim)"
    }
  }
}

def capture-via-x11 [xid: string, out_path: string] {
  try { ^rm --force $out_path | complete | ignore } catch {}
  let result = (^maim -i $xid $out_path | complete)
  if $result.exit_code == 0 and ($out_path | path exists) and ((ls $out_path | get size | first) != 0B) {
    { ok: true, method: "maim" }
  } else {
    {
      ok: false
      error: $"maim failed with exit code ($result.exit_code): ($result.stderr | str trim)"
    }
  }
}

def capture-window [xid: string, out_path: string] {
  capture-via-x11 $xid $out_path
}

def main [
  --pattern: string = "(?i)(sober|roblox)"
  --out-dir: string = ""
  --log-file: string = ""
  --interval: int = 180
  --hold: float = 3.0
  --window-id: string
  --input-mode: string = "focus-xtest"
  --once
] {
  if $interval <= 0 {
    print --stderr "--interval must be positive"
    exit 2
  }
  if $hold <= 0 {
    print --stderr "--hold must be positive"
    exit 2
  }
  if $input_mode != "focus-xtest" and $input_mode != "xsend" {
    print --stderr "--input-mode must be focus-xtest or xsend"
    exit 2
  }

  let home = ($env.HOME | default "/home")
  let out_dir = if ($out_dir | is-empty) {
    $home | path join "Pictures" "roblox"
  } else {
    $out_dir | path expand
  }
  let log_file = if ($log_file | is-empty) {
    $home | path join ".local" "state" "roblox-afk" "roblox-afk.log"
  } else {
    $log_file | path expand
  }
  let log_dir = ($log_file | path dirname)

  ^mkdir -p $out_dir $log_dir | complete | ignore
  ^touch $log_file | complete | ignore

  write-log $log_file "INFO" $"starting pid=($nu.pid) out_dir=($out_dir) log_file=($log_file) pattern=($pattern) interval=($interval)s hold=($hold)s input_mode=($input_mode) once=($once)"

  mut cycle = 0
  loop {
    $cycle += 1
    write-log $log_file "INFO" $"cycle ($cycle): start"

    let niri_window = (try {
      find-niri-target $pattern
    } catch {|err|
      write-log $log_file "ERROR" $"failed to find Niri window: (error-text $err)"
      null
    })

    let cycle_ok = if $niri_window == null {
      write-log $log_file "ERROR" $"cycle ($cycle): no Niri window matched pattern ($pattern); waiting for Sober/Roblox"
      if $once { exit 1 }
      false
    } else {
      let niri_id = ($niri_window | get id)
      let app_id = ((($niri_window | get -o app_id) | default "") | into string)
      let title = ((($niri_window | get -o title) | default "") | into string)
      write-log $log_file "INFO" $"cycle ($cycle): target Niri window id=($niri_id) app_id=\"($app_id)\" title=\"($title)\""

      let resolved = (resolve-x11-window $niri_window $window_id)
      if not $resolved.ok {
        write-log $log_file "ERROR" $"cycle ($cycle): ($resolved.error)"
        let hint = ((($resolved | get -o hint) | default "") | into string)
        if ($hint | is-not-empty) {
          write-log $log_file "ERROR" $"cycle ($cycle): hint: ($hint)"
        }
        if $once { exit 1 }
        false
      } else {
        let xid = ($resolved.xid)
        let geometry = ($resolved.geometry)
        write-log $log_file "INFO" $"cycle ($cycle): resolved X11 window id=($xid) geometry=($geometry.width)x($geometry.height) candidates=($resolved.candidates)"

        let key = if ((^shuf -i 0-1 -n 1 | str trim) == "0") { "Left" } else { "Right" }
        let mode_note = if $input_mode == "focus-xtest" {
          " temporarily focusing X11 window and restoring previous X11 focus after release"
        } else {
          " via XSendEvent"
        }
        write-log $log_file "INFO" $"cycle ($cycle): sending key=($key) keydown and holding for ($hold)s to X11 window ($xid) mode=($input_mode)($mode_note)"
        let hold_result = (hold-key $xid $key $hold $input_mode)
        if $hold_result.ok {
          write-log $log_file "INFO" $"cycle ($cycle): sent key=($key) keyup after ($hold)s"
        } else {
          write-log $log_file "ERROR" $"cycle ($cycle): key hold failed: ($hold_result.error)"
        }

        let shot_path = ($out_dir | path join $"(file-timestamp).png")
        write-log $log_file "INFO" $"cycle ($cycle): screenshot target=($shot_path)"
        let shot_result = (capture-window $xid $shot_path)
        if $shot_result.ok {
          let note = ((($shot_result | get -o note) | default "") | into string)
          let note_suffix = if ($note | is-empty) { "" } else { $" fallback_reason=($note)" }
          write-log $log_file "INFO" $"cycle ($cycle): screenshot saved path=($shot_path) method=($shot_result.method)($note_suffix)"
        } else {
          write-log $log_file "ERROR" $"cycle ($cycle): screenshot failed: ($shot_result.error)"
        }

        ($hold_result.ok and $shot_result.ok)
      }
    }

    if $once {
      if $cycle_ok { exit 0 } else { exit 1 }
    }
    write-log $log_file "INFO" $"sleeping ($interval)s before next cycle"
    ^sleep ($interval | into string)
  }
}
