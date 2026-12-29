#!/usr/bin/env nu

# Toggle the touchpad and show its new niri toggle state in a notification.

^niri msg action toggle-touchpad

# Let niri process the action and emit TouchpadToggled before taking a fresh
# state snapshot from the event stream's initial burst.
sleep 50ms

let result = (^timeout 0.2s niri msg --json event-stream | complete)
let events = (
  $result.stdout
  | lines
  | where {|line| not ($line | is-empty) }
  | each {|line| $line | from json }
)
let touchpad_events = (
  $events
  | where {|event| ($event | get -o TouchpadToggled) != null }
)

if ($touchpad_events | is-empty) {
  error make { msg: "niri event stream did not include TouchpadToggled state" }
}

let on = ($touchpad_events | last | get TouchpadToggled.on)
let status = if $on { "enabled" } else { "disabled" }

^notify-send --app-name=niri --icon=input-touchpad-symbolic --expire-time=2000 "Touchpad" $status
