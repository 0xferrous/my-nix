#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""host-power-probe -- read-only power/thermal telemetry as a tiny HTTP API.

Runs on the *host* laptop. It samples battery, RAPL, CPU frequency, idle
residency, thermals, backlight, PCI/USB runtime power and per-process CPU
itself, keeps the samples in memory, and serves them as JSON to a client on
the VM bridge. Nothing on the host is executed on request except the bounded
CPU load test, and that only with --allow-load.

    nix run nixpkgs#python3 -- host-power-probe.py --bind 192.168.127.1

It prints a URL with a random token; every request needs it. Stop it with
Ctrl-C or GET /v1/quit?t=TOKEN.

Endpoints (all GET, all need the token as ?t= or X-Probe-Token):

    /v1/ping                       liveness, version, what is enabled
    /v1/static                     fixed facts: hardware, battery identity and
                                   health, governor/EPP/profile, GPUs, tools
    /v1/once                       one live sample right now
    /v1/series?since=N&limit=M     accumulated samples, in order
    /v1/mark?label=TEXT            append a marker (for A/B annotations)
    /v1/load?cpu=N&seconds=S       bounded load test (needs --allow-load)
    /v1/quit                       shut down

Read-only by construction: no request path reaches a shell, a path of the
client's choosing, or a file of the client's choosing. The optional tools
(--with-tools) are a fixed list with fixed argv.
"""

from __future__ import annotations

import argparse
import glob
import json
import multiprocessing
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

VERSION = 1

# --------------------------------------------------------------------------
# small readers


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", "replace").strip()
    except OSError:
        return None


def _num(path):
    v = _read(path)
    if v is None:
        return None
    try:
        return int(v)
    except ValueError:
        try:
            return float(v)
        except ValueError:
            return None


def _load_worker(stop_at, queue=None):
    """One load process: fixed integer arithmetic until `stop_at`, then exit.

    A separate spawn-ed process, not a thread: threads sharing the GIL with
    the sampler make every /proc read wait on a GIL handoff, which turned a
    5 ms sample into 10 s. Nothing here touches the network, the disk or the
    host's files.
    """
    x = 0
    iterations = 0
    while time.time() < stop_at:
        for _ in range(20000):
            x = (x * 1103515245 + 12345) & 0x7FFFFFFF
        iterations += 20000
    if queue is not None:
        try:
            queue.put(iterations)
        except Exception:
            pass


def _uptime():
    """/proc/uptime is "seconds.idle seconds"; return the first, in seconds."""
    v = _read("/proc/uptime")
    if not v:
        return None
    try:
        return round(float(v.split()[0]), 1)
    except (ValueError, IndexError):
        return None


def _boolfile(path):
    v = _read(path)
    if v is None:
        return None
    return v.strip().lower() in ("1", "yes", "true", "on")


def _split_first_line(path):
    """`Name<TAB>value` or `value` from the first line of a file."""
    v = _read(path)
    if not v:
        return None
    line = v.splitlines()[0]
    if "\t" in line:
        return line.split("\t", 1)[1].strip()
    return line.strip()


def _walk(base, pattern="*"):
    return sorted(glob.glob(os.path.join(base, pattern)))


def _tool(name):
    return shutil.which(name)


# --------------------------------------------------------------------------
# battery


def _power_supplies():
    return _walk("/sys/class/power_supply")


def battery_facts():
    """Identity, health and charge settings for every battery."""
    out = []
    for dev in _power_supplies():
        if _read(os.path.join(dev, "type")) != "Battery":
            continue
        b = {
            "name": os.path.basename(dev),
            "path": dev,
            "manufacturer": _read(os.path.join(dev, "manufacturer")),
            "model_name": _read(os.path.join(dev, "model_name")),
            "serial_number": _read(os.path.join(dev, "serial_number")),
            "technology": _read(os.path.join(dev, "technology")),
            "cycle_count": _num(os.path.join(dev, "cycle_count")),
            "energy_full_design_uwh": _num(os.path.join(dev, "energy_full_design")),
            "charge_full_design_uah": _num(os.path.join(dev, "charge_full_design")),
            "voltage_min_design_uv": _num(os.path.join(dev, "voltage_min_design")),
            "energy_full_uwh": _num(os.path.join(dev, "energy_full")),
            "charge_full_uah": _num(os.path.join(dev, "charge_full")),
            "charge_control_end_threshold": _num(os.path.join(dev, "charge_control_end_threshold")),
            "charge_control_start_threshold": _num(os.path.join(dev, "charge_control_start_threshold")),
            "charge_behaviour": _read(os.path.join(dev, "charge_behaviour")),
            "present": _boolfile(os.path.join(dev, "present")),
            "has_energy_now": os.path.exists(os.path.join(dev, "energy_now")),
            "has_charge_now": os.path.exists(os.path.join(dev, "charge_now")),
            "has_power_now": os.path.exists(os.path.join(dev, "power_now")),
        }
        # A health percentage the client can read at a glance. Some firmware
        # reports design values in charge units and full values in energy
        # units; only compare like with like.
        design = b["energy_full_design_uwh"]
        full = b["energy_full_uwh"]
        if design and full:
            b["health_pct_of_design"] = round(100.0 * full / design, 1)
        elif b["charge_full_design_uah"] and b["charge_full_uah"]:
            b["health_pct_of_design"] = round(100.0 * b["charge_full_uah"] / b["charge_full_design_uah"], 1)
        out.append(b)
    return out


def ac_online():
    vals = []
    for dev in _power_supplies():
        t = _read(os.path.join(dev, "type"))
        if t in ("Mains", "USB", "USB_C"):
            vals.append(bool(_num(os.path.join(dev, "online"))))
    # "any AC adapter online"
    return any(vals) if vals else None


def battery_sample():
    """Live charge/power, normalised to micro-Wh and micro-W where possible."""
    s = {"ac_online": ac_online(), "bats": []}
    for dev in _power_supplies():
        if _read(os.path.join(dev, "type")) != "Battery":
            continue
        energy = _num(os.path.join(dev, "energy_now"))
        voltage = _num(os.path.join(dev, "voltage_now"))
        charge = _num(os.path.join(dev, "charge_now"))
        if energy is None and charge is not None and voltage:
            # uAh * uV = 1e-12 Wh
            energy = int(charge * voltage * 1e-6)  # -> uWh
        power = _num(os.path.join(dev, "power_now"))
        current = _num(os.path.join(dev, "current_now"))
        if power is None and current is not None and voltage:
            power = int(abs(current) * voltage * 1e-6)  # uA * uV -> uW
        full = _num(os.path.join(dev, "energy_full"))
        if full is None:
            cf = _num(os.path.join(dev, "charge_full"))
            if cf is not None and voltage:
                full = int(cf * voltage * 1e-6)
        s["bats"].append(
            {
                "name": os.path.basename(dev),
                "status": _read(os.path.join(dev, "status")),
                "energy_uwh": energy,
                "full_uwh": full,
                "power_uw": power,
                "voltage_uv": voltage,
                "current_ua": current,
                "capacity_pct": _num(os.path.join(dev, "capacity")),
                "temp_c": (lambda t: None if t is None else round(t / 10.0, 1))(
                    _num(os.path.join(dev, "temp"))
                ),
            }
        )
    return s


# --------------------------------------------------------------------------
# CPU / RAPL / idle / thermals


def rapl_counters():
    """Cumulative microjoules per powercap domain; None if unreadable.

    The counters wrap at `max_energy_range_uj` (65.5 kJ for package-0 on the
    ThinkPad), which is under an hour of load, so the range is reported too
    and the client can unwrap.
    """
    out, maxes = {}, {}
    for d in _walk("/sys/class/powercap", "*"):
        name = _read(os.path.join(d, "name"))
        if not name:
            continue
        val = _num(os.path.join(d, "energy_uj"))
        if val is not None:
            out[name] = val
            m = _num(os.path.join(d, "max_energy_range_uj"))
            if m:
                maxes[name] = m
    if not out:
        return None, None
    return out, maxes or None


def rapl_status():
    """Whether powercap is readable; on Linux >=5.10 the counters are 0400
    when the energy side channel is mitigated, which is why RAPL often needs
    root. Report it instead of silently returning nothing."""
    dirs = sorted(glob.glob("/sys/class/powercap/*"))
    if not dirs:
        return {"present": False, "hint": "no /sys/class/powercap entries: run `modprobe intel_rapl_common` / check CONFIG_POWER_CAP"}
    unreadable = []
    for d in dirs:
        f = os.path.join(d, "energy_uj")
        if os.path.exists(f) and not os.access(f, os.R_OK):
            unreadable.append(os.path.basename(d))
    if unreadable:
        return {"present": True, "readable": False, "unreadable": unreadable[:6], "hint": "counters are root-only (info leak mitigation): run the probe with sudo for RAPL"}
    return {"present": True, "readable": True}


def cpu_facts():
    cpus = _walk("/sys/devices/system/cpu", "cpu[0-9]*")
    f = {"n_cpus": len(cpus), "model": None}
    try:
        with open("/proc/cpuinfo", "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.lower().startswith("model name"):
                    f["model"] = line.split(":", 1)[1].strip()
                    break
    except OSError:
        pass
    cpufreq = "/sys/devices/system/cpu/cpu0/cpufreq"
    f["driver"] = _read(os.path.join(cpufreq, "scaling_driver"))
    f["governor"] = _read(os.path.join(cpufreq, "scaling_governor"))
    f["governors_available"] = _read(os.path.join(cpufreq, "scaling_available_governors"))
    f["epp"] = _read(os.path.join(cpufreq, "energy_performance_preference"))
    f["epp_available"] = _read(os.path.join(cpufreq, "energy_performance_available_preferences"))
    f["no_turbo"] = _num("/sys/devices/system/cpu/intel_pstate/no_turbo")
    f["status"] = _read("/sys/devices/system/cpu/intel_pstate/status")
    f["platform_profile"] = _read("/sys/firmware/acpi/platform_profile")
    f["platform_profile_choices"] = _read("/sys/firmware/acpi/platform_profile_choices")
    f["mem_sleep"] = _read("/sys/power/mem_sleep")
    f["smt"] = _read("/sys/devices/system/cpu/smt/active")
    return f


def cpu_sample():
    freqs = []
    for d in _walk("/sys/devices/system/cpu", "cpu[0-9]*/cpufreq/scaling_cur_freq"):
        v = _num(d)
        if v:
            freqs.append(v)
    s = {"ncpu": os.cpu_count()}
    if freqs:
        s["khz_avg"] = sum(freqs) // len(freqs)
        s["khz_max"] = max(freqs)
        s["khz_min"] = min(freqs)
    s["governor"] = _read("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor")
    s["epp"] = _read("/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference")
    s["profile"] = _read("/sys/firmware/acpi/platform_profile")
    return s


def idle_sample():
    """C-state residency, summed over CPUs, plus the state names."""
    states = {}
    names = {}
    for cpu in _walk("/sys/devices/system/cpu", "cpu[0-9]*/cpuidle"):
        for st in _walk(cpu, "state[0-9]*"):
            i = os.path.basename(st)
            names[i] = _read(os.path.join(st, "name"))
            t = _num(os.path.join(st, "time")) or 0
            u = _num(os.path.join(st, "usage")) or 0
            cur = states.setdefault(i, [0, 0])
            cur[0] += t
            cur[1] += u
    return {"states": {k: {"name": names[k], "time_us": v[0], "usage": v[1]} for k, v in states.items()}}


_IRQ_RE = re.compile(r"^\s*([0-9]+|[A-Za-z0-9_.:\-]+):")


def interrupt_sources():
    """Cumulative per-source interrupt counts, busiest 24 only."""
    try:
        with open("/proc/interrupts", "r", encoding="utf-8", errors="replace") as fh:
            lines = fh.readlines()
    except OSError:
        return None
    out = {}
    for line in lines[1:]:
        m = _IRQ_RE.match(line)
        if not m:
            continue
        parts = line.split()
        nums = []
        rest = []
        for p in parts[1:]:
            if p.isdigit():
                nums.append(int(p))
            else:
                rest.append(p)
        if not nums:
            continue
        label = " ".join(rest[:3])[:60]
        key = f"{m.group(1)} {label}".strip()
        out[key] = sum(nums)
    top = sorted(out.items(), key=lambda kv: -kv[1])[:24]
    return dict(top)


def thermal_sample():
    out = {}
    for z in _walk("/sys/class/thermal", "thermal_zone[0-9]*"):
        t = _num(os.path.join(z, "temp"))
        if t is None:
            continue
        name = _read(os.path.join(z, "type")) or os.path.basename(z)
        out[name] = round(t / 1000.0, 1)
    # hwmon sensors too: some machines expose package/core there only
    for h in _walk("/sys/class/hwmon", "hwmon[0-9]*"):
        base = _read(os.path.join(h, "name")) or os.path.basename(h)
        for i in range(1, 8):
            v = _num(os.path.join(h, f"temp{i}_input"))
            if v is None:
                continue
            lab = _read(os.path.join(h, f"temp{i}_label")) or f"temp{i}"
            out[f"{base}/{lab}"] = round(v / 1000.0, 1)
    return out


def hwmon_power():
    """GPU/NVMe/etc. power inputs in uW, where hwmon exposes them."""
    out = {}
    for h in _walk("/sys/class/hwmon", "hwmon[0-9]*"):
        base = _read(os.path.join(h, "name")) or os.path.basename(h)
        for i in range(1, 5):
            for suffix in ("_average", "_input"):
                v = _num(os.path.join(h, f"power{i}{suffix}"))
                if v is not None:
                    out[f"{base}/power{i}{suffix}"] = v
    return out or None


def backlight_sample():
    out = {}
    for b in _walk("/sys/class/backlight", "*"):
        out[os.path.basename(b)] = {
            "brightness": _num(os.path.join(b, "brightness")),
            "actual": _num(os.path.join(b, "actual_brightness")),
            "max": _num(os.path.join(b, "max_brightness")),
        }
    return out


# --------------------------------------------------------------------------
# PCI / USB / SATA runtime power


def pci_power():
    out = []
    for d in _walk("/sys/bus/pci/devices", "*"):
        cls = _read(os.path.join(d, "class")) or ""
        drv = os.path.basename(os.path.realpath(os.path.join(d, "driver")))
        if drv == "driver":  # no driver
            drv = None
        entry = {
            "addr": os.path.basename(d),
            "class": cls,
            "driver": drv,
            "runtime_status": _read(os.path.join(d, "power/runtime_status")),
            "control": _read(os.path.join(d, "power/control")),
            "boot_vga": _read(os.path.join(d, "boot_vga")),
        }
        # Display controllers and the loud devices are what matter.
        if cls.startswith("0x03") or (drv in ("nvidia", "amdgpu", "i915", "xe", "nouveau", "radeon")):
            out.append(entry)
    return out


def usb_power():
    auto = on = 0
    on_list = []
    for d in _walk("/sys/bus/usb/devices", "*"):
        c = _read(os.path.join(d, "power/control"))
        if c is None:
            continue
        if c == "auto":
            auto += 1
        elif c == "on":
            on += 1
            name = _read(os.path.join(d, "product")) or os.path.basename(d)
            if len(on_list) < 12:
                on_list.append(name[:40])
    return {"auto": auto, "on": on, "on_names": on_list}


def sata_link_power():
    out = {}
    for h in _walk("/sys/class/scsi_host", "host[0-9]*"):
        v = _read(os.path.join(h, "link_power_management_policy"))
        if v is not None:
            out[os.path.basename(h)] = v
    return out or None


def suspend_stats():
    base = "/sys/power/suspend_stats"
    out = {}
    for f in ("success", "fail", "last_failed_dev", "last_failed_errno", "last_failed_step"):
        v = _read(os.path.join(base, f))
        if v is not None:
            out[f] = v
    return out or None


# --------------------------------------------------------------------------
# processes



def _proc_tick_map(prev, hz, nprocs=10):
    """Per-process CPU since the previous call.

    Percentages are against wall-clock time, not against the summed ticks of
    every live process: that sum *shrinks* when processes exit, which would
    make the share meaningless (and negative) on a busy machine.
    """
    cur = {}
    dstate = []
    try:
        pids = [p for p in os.listdir("/proc") if p.isdigit()]
    except OSError:
        return [], {}, []
    for pid in pids:
        try:
            with open(f"/proc/{pid}/stat", "rb") as f:
                data = f.read().decode("utf-8", "replace")
        except OSError:
            continue
        try:
            rp = data.rindex(")")
            name = data[data.index("(") + 1 : rp]
            rest = data[rp + 2 :].split()
            utime, stime = int(rest[11]), int(rest[12])
            rss = int(rest[21])
        except (ValueError, IndexError):
            continue
        cur[pid] = (utime + stime, name, rss)
        if len(rest) > 0 and rest[0] == "D":
            dstate.append({"pid": int(pid), "name": name[:40]})
    out = []
    now = time.monotonic()
    if prev and prev.get("pids"):
        dt = now - prev.get("t", now)
        ncpu = os.cpu_count() or 1
        if dt > 0:
            top = []
            for pid, (ticks, name, rss) in cur.items():
                p = prev["pids"].get(pid)
                if not p:
                    continue
                d = ticks - p[0]
                if d <= 0:
                    continue
                top.append((d, pid, name, rss))
            top.sort(reverse=True)
            for d, pid, name, rss in top[:nprocs]:
                one_core = 100.0 * d / (hz * dt)
                out.append(
                    {
                        "pid": int(pid),
                        "name": name[:40],
                        "cpu_pct": round(one_core, 1),
                        "cpu_pct_of_machine": round(one_core / ncpu, 1),
                        "cpu_s": round(d / hz, 3),
                        "rss_mb": round(rss * 4096 / 1048576.0, 1),
                    }
                )
    return out, {"t": now, "pids": cur}, dstate


def upower_history(kind="charge", limit=4000):
    """UPower's own recorded history: /var/lib/upower/*.dat, `t value state`.

    This is the retrospective record of what the battery actually did, so a
    drain event can be located after the fact instead of only reproduced.
    """
    kind = "rate" if str(kind).lower().startswith("r") else "charge"
    files = sorted(glob.glob(f"/var/lib/upower/history-{kind}-*.dat"))
    out = {"kind": kind, "files": [], "points": []}
    for f in files:
        out["files"].append(os.path.basename(f))
        try:
            with open(f, "r", encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    parts = line.split()
                    if len(parts) < 2:
                        continue
                    try:
                        out["points"].append([int(parts[0]), float(parts[1]), parts[2] if len(parts) > 2 else None])
                    except ValueError:
                        continue
        except OSError as e:
            out.setdefault("errors", []).append(f"{os.path.basename(f)}: {e.strerror}")
    out["points"] = out["points"][-limit:]
    out["count"] = len(out["points"])
    return out


def processes(state=None, name=None, limit=80):
    """Live process table, narrow enough to find a suspend blocker.

    A task in state D with a FUSE wait is what refuses to freeze; this one
    answers "which process, whose child, waiting on what" without a shell.
    """
    out = []
    want = (name or "").lower()
    try:
        pids = [p for p in os.listdir("/proc") if p.isdigit()]
    except OSError:
        return []
    for pid in pids:
        try:
            with open(f"/proc/{pid}/stat", "rb") as f:
                data = f.read().decode("utf-8", "replace")
        except OSError:
            continue
        try:
            rp = data.rindex(")")
            comm = data[data.index("(") + 1 : rp]
            rest = data[rp + 2 :].split()
            st, ppid = rest[0], int(rest[1])
        except (ValueError, IndexError):
            continue
        if state and st != state:
            continue
        if want and want not in comm.lower():
            continue
        raw = _read(f"/proc/{pid}/cmdline") or ""
        out.append(
            {
                "pid": int(pid),
                "comm": comm[:40],
                "state": st,
                "ppid": ppid,
                "wchan": (_read(f"/proc/{pid}/wchan") or "")[:40],
                "cmdline": raw.replace("\x00", " ").replace("\0", " ").strip()[:200],
            }
        )
        if len(out) >= limit:
            break
    return out


def cpustat_sample():
    """Machine-wide CPU time and busy share from /proc/stat.

    Returns cumulative ticks per bucket plus the absolute totals, so the
    client can integrate over any window (busy share, and how much of the
    time the CPUs sat in iowait).
    """
    try:
        with open("/proc/stat", "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if not line.startswith("cpu "):
                    continue
                f = [int(x) for x in line.split()[1:11]]
                names = ["user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal", "guest", "guest_nice"]
                d = dict(zip(names, f))
                busy = d["user"] + d["nice"] + d["system"] + d["irq"] + d["softirq"] + d["steal"]
                return {"abs": d, "busy_abs": busy, "total_abs": sum(f[:8])}
    except (OSError, ValueError):
        pass
    return None


# --------------------------------------------------------------------------
# optional fixed-argv tools


def tool_facts():
    t = {}
    for name in ("nvidia-smi", "powertop", "tlp", "tlp-stat", "auto-cpufreq", "thermald", "sensors", "lspci", "upower", "powerprofilesctl"):
        p = _tool(name)
        if p:
            t[name] = p
    return t


def nvidia_facts():
    if not _tool("nvidia-smi"):
        return None
    try:
        r = subprocess.run(
            [
                "nvidia-smi",
                "--query-gpu=name,driver_version,power.draw,power.limit,utilization.gpu,memory.used,persistence_mode",
                "--format=csv,noheader,nounits",
            ],
            capture_output=True,
            text=True,
            timeout=3,
        )
        if r.returncode != 0:
            return {"error": (r.stderr or "").strip()[:200]}
        gpus = []
        for line in r.stdout.strip().splitlines():
            parts = [p.strip() for p in line.split(",")]
            gpus.append(
                {
                    "name": parts[0] if len(parts) > 0 else None,
                    "driver": parts[1] if len(parts) > 1 else None,
                    "power_w": parts[2] if len(parts) > 2 else None,
                    "power_limit_w": parts[3] if len(parts) > 3 else None,
                    "util_pct": parts[4] if len(parts) > 4 else None,
                    "mem_used_mb": parts[5] if len(parts) > 5 else None,
                    "persistence": parts[6] if len(parts) > 6 else None,
                }
            )
        return {"gpus": gpus}
    except (OSError, subprocess.SubprocessError) as e:
        return {"error": str(e)[:200]}


def kernel_log(lines=300):
    """This boot's kernel messages, a fixed-argv read-only call.

    The suspend/resume story lives here: PM: suspend entry, wakeup sources,
    lid and power-key events, ACPI errors. Without it a suspend loop is
    invisible.
    """
    lines = max(10, min(int(lines), 1000))
    cmds = [
        ["journalctl", "-b", "-k", "-o", "short-iso", "--no-pager", "-n", str(lines)],
        ["dmesg", "--time-format=iso", "-T"],
    ]
    for cmd in cmds:
        if not shutil.which(cmd[0]):
            continue
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.SubprocessError) as e:
            return {"source": cmd[0], "error": str(e)[:200]}
        if r.returncode == 0:
            out = [ln[:400] for ln in r.stdout.splitlines() if ln.strip()]
            return {"source": cmd[0], "lines": out[-lines:]}
        return {"source": cmd[0], "error": (r.stderr or "").strip()[:200]}
    return {"source": None, "error": "no journalctl or dmesg in PATH"}


def powertop_csv(seconds=20):
    """`powertop --time=S --csv=-`: wakeup and power attribution.

    Measurement only. No --auto-tune, nothing is changed. Needs root for the
    interesting columns (wakeups, package power); without it powertop prints
    what it can and says so.
    """
    seconds = max(10, min(int(seconds), 60))
    if not shutil.which("powertop"):
        return {"error": "powertop not in PATH"}
    try:
        r = subprocess.run(
            ["powertop", "--time", str(seconds), "--csv", "-"],
            capture_output=True,
            text=True,
            timeout=seconds + 30,
        )
    except subprocess.TimeoutExpired:
        return {"error": "powertop timed out"}
    except (OSError, subprocess.SubprocessError) as e:
        return {"error": str(e)[:200]}
    lines = [ln[:300] for ln in (r.stdout or "").splitlines() if ln.strip()]
    return {
        "seconds": seconds,
        "returncode": r.returncode,
        "stderr": (r.stderr or "").strip()[:400],
        "lines": lines[:400],
    }


def fuse_mounts():
    """FUSE / virtiofs / 9p mounts: the usual suspects for a task that refuses
    to freeze at suspend (the kernel names `vring_worker` in the trace)."""
    out = []
    try:
        with open("/proc/mounts", "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                parts = line.split()
                if len(parts) < 4:
                    continue
                dev, mnt, fstype = parts[0], parts[1], parts[2]
                if any(k in fstype for k in ("fuse", "virtiofs", "9p")):
                    out.append({"device": dev, "mount": mnt, "fstype": fstype, "options": parts[3][:200]})
    except OSError:
        return None
    return out


def static_facts(opts):
    facts = {
        "probe_version": VERSION,
        "collected_at": time.time(),
        "hostname": socket.gethostname(),
        "kernel": _read("/proc/sys/kernel/osrelease"),
        "os_release": _read("/etc/os-release"),
        "cmdline": _read("/proc/cmdline"),
        "dmi": {
            "sys_vendor": _read("/sys/class/dmi/id/sys_vendor"),
            "product_name": _read("/sys/class/dmi/id/product_name"),
            "product_version": _read("/sys/class/dmi/id/product_version"),
            "board_name": _read("/sys/class/dmi/id/board_name"),
            "bios_version": _read("/sys/class/dmi/id/bios_version"),
            "chassis_type": _num("/sys/class/dmi/id/chassis_type"),
        },
        "cpu": cpu_facts(),
        "batteries": battery_facts(),
        "power_supplies": [
            {
                "name": os.path.basename(d),
                "type": _read(os.path.join(d, "type")),
                "online": _num(os.path.join(d, "online")),
            }
            for d in _power_supplies()
        ],
        "pci_display": pci_power(),
        "sata_link_power": sata_link_power(),
        "suspend_stats": suspend_stats(),
        "acpi_wakeup": _read("/proc/acpi/wakeup"),
        "dmesg_restrict": _num("/proc/sys/kernel/dmesg_restrict"),
        "fuse_mounts": fuse_mounts(),
        "loadavg": [round(x, 2) for x in os.getloadavg()],
        "backlight": backlight_sample(),
        "hwmon_power": hwmon_power(),
        "thermal": thermal_sample(),
        "boot_id": _read("/proc/sys/kernel/random/boot_id"),
        "uptime_s": _uptime(),
        "rapl": rapl_status(),
        "tools_present": tool_facts(),
        "offer": {"load_allowed": opts.allow_load, "tools": opts.with_tools},
    }
    if opts.with_tools:
        facts["nvidia_smi"] = nvidia_facts()
    return facts


# --------------------------------------------------------------------------
# the sampler


class Sampler:
    def __init__(self, opts):
        self.opts = opts
        self.lock = threading.Lock()
        self.rows = []
        self.next_seq = 0
        self.prev_proc = None
        self.prev_irq = None
        self.prev_idle = None
        self.hz = os.sysconf("SC_CLK_TCK") or 100
        self.nproc_detail = 10
        self.load_state = None
        self.load_procs = []
        self.started = time.time()
        self.boot_id = _read("/proc/sys/kernel/random/boot_id")
        self.errors = 0
        self.max_rows = int(opts.window / opts.interval) + 8

    # -- one sample ---------------------------------------------------------
    def sample(self):
        row = {
            "seq": self.next_seq,
            "t": round(time.time(), 3),
            "mono": round(time.monotonic(), 3),
            "boot_id": self.boot_id,
            "uptime_s": _uptime(),
        }
        row.update(self._sample_body())
        return row

    def _sample_body(self):
        body = {"bat": battery_sample()}
        body["rapl_uj"], body["rapl_max_uj"] = rapl_counters()
        body["cpu"] = cpu_sample()
        body["thermal"] = thermal_sample()
        body["hwmon_power"] = hwmon_power()
        body["backlight"] = backlight_sample()
        body["pci"] = pci_power()
        body["usb"] = usb_power()
        body["irq_abs"] = interrupt_sources()
        body["proc_top"], self.prev_proc, body["dstate"] = _proc_tick_map(self.prev_proc, self.hz, self.nproc_detail)
        body["cpustat"] = cpustat_sample()
        body["loadavg"] = [round(x, 2) for x in os.getloadavg()]
        ctxt = None
        try:
            with open("/proc/stat", "r", encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    if line.startswith("ctxt"):
                        ctxt = int(line.split()[1])
                        break
        except OSError:
            pass
        body["ctxt_abs"] = ctxt
        if self.load_state:
            body["load"] = dict(self.load_state)
        return body

    def idle_row(self):
        s = idle_sample()
        out = {"idle_abs": s["states"]}
        return out

    # -- loop ---------------------------------------------------------------
    def add(self, row):
        with self.lock:
            self.rows.append(row)
            self.next_seq = max(self.next_seq, row["seq"] + 1)
            if len(self.rows) > self.max_rows:
                del self.rows[: len(self.rows) - self.max_rows]

    def run(self):
        interval = self.opts.interval
        next_t = time.monotonic()
        idle_every = 10
        i = 0
        while True:
            try:
                row = self.sample()
                if i % idle_every == 0:
                    row.update(self.idle_row())
                self.add(row)
            except Exception:  # never die on a transient /proc race
                self.errors += 1
                if self.opts.verbose:
                    traceback.print_exc()
            i += 1
            next_t += interval
            delay = next_t - time.monotonic()
            if delay < 0:
                next_t = time.monotonic()
                delay = 0
            time.sleep(delay)

    # -- series ------------------------------------------------------------
    def series(self, since, limit):
        with self.lock:
            rows = [r for r in self.rows if r["seq"] >= since]
        if limit:
            rows = rows[:limit]
        nxt = rows[-1]["seq"] + 1 if rows else since
        return {"first": self.rows[0]["seq"] if self.rows else since, "next": nxt, "rows": rows}

    def mark(self, label):
        row = {
            "seq": self.next_seq,
            "t": round(time.time(), 3),
            "mono": round(time.monotonic(), 3),
            "marker": label,
            "boot_id": self.boot_id,
        }
        self.add(row)
        return row

    # -- bounded load ------------------------------------------------------
    def start_load(self, cpu, seconds):
        if self.load_state and self.load_state.get("until", 0) > time.time():
            return {"error": "a load test is already running", "load": self.load_state}
        cpu = max(1, min(cpu, os.cpu_count() or 1))
        seconds = max(5, min(seconds, 900))
        load_id = secrets.token_hex(4)
        stop_at = time.time() + seconds
        self.load_state = {"id": load_id, "cpu": cpu, "started": round(time.time(), 3), "until": round(stop_at, 3)}
        self.load_procs = []

        procs = []
        queue = None
        try:
            ctx = multiprocessing.get_context("spawn")
            queue = ctx.Queue()
            for _ in range(cpu):
                pr = ctx.Process(target=_load_worker, args=(stop_at, queue), daemon=True)
                pr.start()
                procs.append(pr)
        except (OSError, ValueError) as e:  # extremely unlikely; report it
            self.load_state = {"error": str(e)[:120]}
            return {"error": str(e)[:120]}
        self.load_procs = procs

        def finish():
            for pr in procs:
                pr.join()
            iterations = 0
            while queue is not None:
                try:
                    iterations += queue.get_nowait()
                except Exception:
                    break
            elapsed = max(0.001, stop_at - self.load_state.get("started", stop_at - seconds))
            self.load_state = {
                "id": load_id,
                "cpu": cpu,
                "started": self.load_state.get("started"),
                "until": stop_at,
                "done": True,
                "iterations": iterations,
                "iters_per_s": round(iterations / elapsed, 1),
                "iters_per_s_per_cpu": round(iterations / elapsed / cpu, 1),
            }

        threading.Thread(target=finish, daemon=True).start()
        return {"load": self.load_state}


# --------------------------------------------------------------------------
# HTTP


class Handler(BaseHTTPRequestHandler):
    server_version = f"host-power-probe/{VERSION}"
    protocol_version = "HTTP/1.1"
    sampler = None
    opts = None

    def log_message(self, fmt, *args):
        if self.opts.quiet:
            return
        sys.stderr.write("%s %s %s\n" % (time.strftime("%H:%M:%S"), self.address_string(), fmt % args))

    def _send(self, code, body, ctype="application/json"):
        raw = body if isinstance(body, bytes) else json.dumps(body, separators=(",", ":")).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(raw)
        except BrokenPipeError:
            pass

    def _authorised(self, q):
        tok = self.opts.token
        if not tok:
            return True
        got = q.get("t", [None])[0] or self.headers.get("X-Probe-Token")
        return bool(got) and secrets.compare_digest(got, tok)

    def do_GET(self):
        try:
            self._route()
        except Exception:
            traceback.print_exc()
            self._send(500, {"error": "internal error"})

    def _route(self):
        u = urlparse(self.path)
        q = parse_qs(u.query[:2000])
        if u.path != "/v1/ping" and not self._authorised(q):
            self._send(403, {"error": "bad or missing token"})
            return

        if u.path == "/v1/ping":
            s = self.sampler
            self._send(
                200,
                {
                    "ok": True,
                    "probe_version": VERSION,
                    "uptime_s": round(time.time() - s.started, 1),
                    "samples": len(s.rows),
                    "interval_s": self.opts.interval,
                    "window_s": self.opts.window,
                    "load_allowed": self.opts.allow_load,
                    "tools": self.opts.with_tools,
                    "errors": s.errors,
                    "auth_required": bool(self.opts.token),
                },
            )
            return

        if u.path == "/v1/static":
            self._send(200, static_facts(self.opts))
            return

        if u.path == "/v1/once":
            row = self.sampler.sample()
            self._send(200, row)
            return

        if u.path == "/v1/series":
            try:
                since = int(q.get("since", ["0"])[0])
                limit = int(q.get("limit", ["0"])[0])
            except ValueError:
                self._send(400, {"error": "since/limit must be integers"})
                return
            self._send(200, self.sampler.series(max(0, since), max(0, min(limit, 5000))))
            return

        if u.path == "/v1/mark":
            label = (q.get("label", [""])[0] or "")[:200]
            if not label:
                self._send(400, {"error": "label required"})
                return
            self._send(200, self.sampler.mark(label))
            return

        if u.path == "/v1/load":
            if not self.opts.allow_load:
                self._send(403, {"error": "load test disabled (start the probe with --allow-load)"})
                return
            try:
                cpu = int(q.get("cpu", ["1"])[0])
                seconds = int(q.get("seconds", ["60"])[0])
            except ValueError:
                self._send(400, {"error": "cpu/seconds must be integers"})
                return
            self._send(200, self.sampler.start_load(cpu, seconds))
            return

        if u.path == "/v1/upower-history":
            self._send(200, upower_history((q.get("kind", ["charge"])[0] or "charge")))
            return

        if u.path == "/v1/processes":
            try:
                lim = int(q.get("limit", ["80"])[0])
            except ValueError:
                lim = 80
            self._send(
                200,
                {
                    "processes": processes(
                        state=(q.get("state", [None])[0] or None),
                        name=(q.get("name", [None])[0] or None),
                        limit=max(1, min(lim, 500)),
                    )
                },
            )
            return

        if u.path == "/v1/powertop":
            if not self.opts.with_tools:
                self._send(403, {"error": "powertop disabled (start with --with-tools)"})
                return
            try:
                secs = int(q.get("seconds", ["20"])[0])
            except ValueError:
                secs = 20
            self._send(200, powertop_csv(secs))
            return

        if u.path == "/v1/kernel-log":
            if not self.opts.with_tools:
                self._send(403, {"error": "kernel log disabled (start with --with-tools)"})
                return
            try:
                n = int(q.get("lines", ["300"])[0])
            except ValueError:
                n = 300
            self._send(200, kernel_log(n))
            return

        if u.path == "/v1/quit":
            self._send(200, {"ok": True, "stopping": True})
            threading.Thread(target=self.server.shutdown, daemon=True).start()
            return

        self._send(404, {"error": "no such endpoint", "endpoints": self._endpoints()})

    @staticmethod
    def _endpoints():
        return [
            "/v1/ping",
            "/v1/static",
            "/v1/once",
            "/v1/series?since=N&limit=M",
            "/v1/mark?label=TEXT",
            "/v1/load?cpu=N&seconds=S",
            "/v1/kernel-log?lines=N",
            "/v1/powertop?seconds=N (needs --with-tools and root)",
            "/v1/processes?state=D&name=TEXT&limit=N",
            "/v1/upower-history?kind=charge|rate",
            "/v1/quit",
        ]


# --------------------------------------------------------------------------
# offline modes


def record(opts):
    """Sample to a JSONL file, no server. Prints a one-line summary at the end."""
    s = Sampler(opts)
    path = opts.record
    started = time.time()
    n = 0
    i = 0
    with open(path, "a", encoding="utf-8") as fh:
        while time.time() - started < opts.duration:
            try:
                row = s.sample()
                row["seq"] = s.next_seq
                s.next_seq += 1
                if i % 10 == 0:
                    row.update(s.idle_row())
                fh.write(json.dumps(row, separators=(",", ":")) + "\n")
                fh.flush()
                n += 1
                i += 1
            except Exception:
                s.errors += 1
            time.sleep(opts.interval)
    print(f"wrote {n} samples to {path} in {round(time.time()-started,1)}s ({s.errors} errors)")


def once(opts):
    s = Sampler(opts)
    row = s.sample()
    row.update(s.idle_row())
    if opts.json_static:
        row["static"] = static_facts(opts)
    print(json.dumps(row, indent=2 if not opts.compact else None, separators=None if not opts.compact else (",", ":")))


# --------------------------------------------------------------------------


def main(argv=None):
    p = argparse.ArgumentParser(
        description="Read-only power telemetry as a small HTTP API. Run on the host; read from the VM.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    p.add_argument("--bind", default="192.168.127.1", help="address to listen on (the VM bridge, not the LAN)")
    p.add_argument("--port", type=int, default=8787)
    p.add_argument("--token", default=None, help="shared token; default: random, printed once")
    p.add_argument("--no-token", action="store_true", help="disable the token (not recommended)")
    p.add_argument("--interval", type=float, default=2.0, help="sampling period, seconds")
    p.add_argument("--window", type=float, default=21600, help="seconds of samples kept in memory")
    p.add_argument("--once", action="store_true", help="print one sample and exit")
    p.add_argument("--record", metavar="FILE", help="sample to a JSONL file instead of serving")
    p.add_argument("--duration", type=float, default=300, help="seconds to record with --record")
    p.add_argument("--json-static", action="store_true", help="with --once, include the static facts")
    p.add_argument("--compact", action="store_true", help="with --once, print compact JSON")
    p.add_argument("--with-tools", action="store_true", help="allow a fixed list of read-only tools (nvidia-smi, ...)")
    p.add_argument("--allow-load", action="store_true", help="allow /v1/load, a bounded CPU load test")
    p.add_argument("--verbose", action="store_true")
    p.add_argument("--quiet", action="store_true", help="do not log requests")
    opts = p.parse_args(argv)

    if opts.interval < 0.5:
        p.error("--interval must be >= 0.5")
    if opts.no_token:
        opts.token = None
    elif not opts.token:
        opts.token = secrets.token_hex(16)

    if opts.once:
        once(opts)
        return 0
    if opts.record:
        record(opts)
        return 0

    sampler = Sampler(opts)
    Handler.sampler = sampler
    Handler.opts = opts
    sampler.add(sampler.sample())  # so /v1/series has something immediately

    threading.Thread(target=sampler.run, daemon=True).start()

    try:
        httpd = ThreadingHTTPServer((opts.bind, opts.port), Handler)
    except OSError as e:
        print(f"cannot listen on {opts.bind}:{opts.port}: {e}", file=sys.stderr)
        print("hint: --bind 127.0.0.1 for a local-only run, or check the firewall", file=sys.stderr)
        return 1

    tok = opts.token or "(none)"
    base = f"http://{opts.bind}:{opts.port}"
    print("host-power-probe v%d" % VERSION)
    print(f"  listening   {base}  (interval {opts.interval}s, {opts.window/3600:.1f}h window)")
    print(f"  token       {tok}")
    print(f"  static      {base}/v1/static?t={tok}")
    print(f"  series      {base}/v1/series?since=0&t={tok}")
    print(f"  load test   {'enabled' if opts.allow_load else 'disabled (--allow-load)'}, tools {'on' if opts.with_tools else 'off (--with-tools)'}")
    print("  stop        Ctrl-C, or GET /v1/quit")
    sys.stdout.flush()

    try:
        httpd.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        print("\nstopping")
    finally:
        httpd.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
