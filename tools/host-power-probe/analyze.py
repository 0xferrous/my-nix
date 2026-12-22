#!/usr/bin/env python3
"""Analyse a host-power-probe series. Not shipped to the host; used by the agent.

    curl -s --noproxy '*' "http://192.168.127.1:8787/v1/series?since=0&t=$TOK" > series.json
    python3 analyze.py series.json [--windows]

Reads either a /v1/series response, a --record JSONL file, or /v1/once JSON.
Prints one block per window (windows are split at /v1/mark labels).
"""

from __future__ import annotations

import json
import statistics
import sys

C0 = {"POLL", "C0"}


def load(path):
    raw = open(path, "r", encoding="utf-8").read().strip()
    if not raw:
        return []
    try:
        d = json.loads(raw)
        if isinstance(d, dict):
            return d.get("rows", [d])
        return d
    except json.JSONDecodeError:
        return [json.loads(line) for line in raw.splitlines() if line.strip()]


def bat_of(row):
    bats = (row.get("bat") or {}).get("bats") or []
    return bats[0] if bats else None


def diffs(rows, key):
    """Yield (row, delta) for a cumulative counter from row[key]."""
    prev = None
    for r in rows:
        v = r.get(key)
        if v is None:
            continue
        if prev is not None:
            yield r, v - prev
        prev = v


def window_stats(rows, label=""):
    out = {"label": label, "samples": len(rows)}
    t0, t1 = rows[0].get("t"), rows[-1].get("t")
    if not (t0 and t1) or t1 <= t0:
        out["error"] = "not enough time"
        return out
    dur = t1 - t0
    out["duration_s"] = round(dur, 1)

    # --- battery -----------------------------------------------------------
    powers, sockets = [], []
    energies, ups = [], []
    for r in rows:
        b = bat_of(r)
        if not b:
            continue
        if b.get("power_uw"):
            powers.append(b["power_uw"] / 1e6)
            sockets.append((r.get("bat") or {}).get("ac_online"))
        if b.get("energy_uwh") is not None:
            energies.append((r["t"], b["energy_uwh"] / 1e6))
    if powers:
        out["bat_avg_w"] = round(sum(powers) / len(powers), 2)
        out["bat_max_w"] = round(max(powers), 2)
        out["bat_median_w"] = round(statistics.median(powers), 2)
        if sockets and sockets[0] is not None:
            out["ac_online"] = sockets[0]
    if len(energies) >= 2:
        wh = energies[0][1] - energies[-1][1]
        out["energy_delta_wh"] = round(wh, 2)
        out["energy_rate_w"] = round(wh / (dur / 3600.0), 2)
    if powers and "energy_delta_wh" in out:
        integ = sum(powers) * (dur / len(powers)) / 3600.0
        out["integrated_wh"] = round(integ, 2)
        if out["energy_delta_wh"]:
            out["gauge_ratio_reported_over_measured"] = round(
                out["energy_delta_wh"] / integ, 3
            )

    # --- RAPL --------------------------------------------------------------
    names = set()
    for r in rows:
        for k in (r.get("rapl_uj") or {}):
            names.add(k)
    rapl = {}
    for n in names:
        series = [(r["t"], (r.get("rapl_uj") or {})[n], (r.get("rapl_max_uj") or {}).get(n)) for r in rows if (r.get("rapl_uj") or {}).get(n) is not None]
        if len(series) < 2:
            continue
        joules = 0.0
        for (t0, v0, mx), (t1, v1, _) in zip(series, series[1:]):
            d = v1 - v0
            if d < 0:
                # counter wrapped: add the range when the probe reports it
                d = (mx - v0 + v1) if mx else 0
            joules += d
        rapl[n] = round(joules / 1e6 / dur, 2)  # W
    if rapl:
        out["rapl_w"] = rapl
        pkg = [v for k, v in rapl.items() if k.startswith("package")]
        if pkg:
            out["pkg_w"] = round(sum(pkg), 2)
            if "bat_avg_w" in out and out["bat_avg_w"]:
                out["pkg_share_of_battery"] = round(out["pkg_w"] / out["bat_avg_w"], 2)

    # --- APU socket power (amdgpu hwmon: includes cores, iGPU and fabric) ---
    apu = []
    for r in rows:
        hp = r.get("hwmon_power") or {}
        v = hp.get("amdgpu/power1_average") or hp.get("amdgpu/power1_input")
        if v:
            apu.append(v / 1e6)
    if apu:
        out["apu_socket_w_avg"] = round(sum(apu) / len(apu), 2)
        out["apu_socket_w_max"] = round(max(apu), 2)

    # --- CPU ---------------------------------------------------------------
    cs = [r["cpustat"] for r in rows if r.get("cpustat")]
    if len(cs) >= 2:
        busy = cs[-1]["busy_abs"] - cs[0]["busy_abs"]
        total = cs[-1]["total_abs"] - cs[0]["total_abs"]
        out["cpu_busy_pct"] = round(100.0 * busy / total, 1) if total else None
        iow = cs[-1]["abs"]["iowait"] - cs[0]["abs"]["iowait"]
        out["iowait_pct"] = round(100.0 * iow / total, 1) if total else None
        if out.get("pkg_w") and out.get("cpu_busy_pct"):
            out["w_per_machine_pct_cpu"] = round(out["pkg_w"] / out["cpu_busy_pct"], 3)

    khz = [r["cpu"]["khz_avg"] for r in rows if r.get("cpu", {}).get("khz_avg")]
    if khz:
        out["khz_avg"] = int(statistics.mean(khz))
        out["khz_max_seen"] = max(khz)
    govs = {r["cpu"].get("governor") for r in rows if r.get("cpu")}
    out["governors_seen"] = sorted(g for g in govs if g)
    profs = {r["cpu"].get("profile") for r in rows if r.get("cpu")}
    out["profiles_seen"] = sorted(p for p in profs if p)

    # --- display -----------------------------------------------------------
    bl = []
    for r in rows:
        for name, v in (r.get("backlight") or {}).items():
            if v.get("actual") is not None and v.get("max"):
                bl.append(100.0 * v["actual"] / v["max"])
    if bl:
        out["backlight_avg_pct"] = round(statistics.mean(bl), 1)
        out["backlight_seen_pct"] = sorted({round(x) for x in bl})

    # --- thermals ----------------------------------------------------------
    temps = []
    for r in rows:
        for k, v in (r.get("thermal") or {}).items():
            if "Tctl" in k or "package" in k or "x86_pkg" in k or "edge" in k or "cpu" in k.lower():
                temps.append(v)
    if temps:
        out["cpu_temp_avg_c"] = round(statistics.mean(temps), 1)
        out["cpu_temp_max_c"] = max(temps)

    # --- dGPU / PCI --------------------------------------------------------
    gpu_states = {}
    for r in rows:
        for d in r.get("pci") or []:
            key = f"{d['driver']}@{d['addr']}"
            gpu_states.setdefault(key, []).append(d.get("runtime_status"))
    if gpu_states:
        out["gpu_runtime"] = {
            k: {s: v.count(s) for s in set(v) if s} for k, v in gpu_states.items()
        }

    # --- interrupts --------------------------------------------------------
    irq_tot = []
    for r in rows:
        if r.get("irq_abs"):
            irq_tot.append((r["t"], sum(r["irq_abs"].values())))
    if len(irq_tot) >= 2:
        out["irq_per_s"] = round((irq_tot[-1][1] - irq_tot[0][1]) / (irq_tot[-1][0] - irq_tot[0][0]), 1)
    ctxt = [(r["t"], r["ctxt_abs"]) for r in rows if r.get("ctxt_abs")]
    if len(ctxt) >= 2:
        out["ctx_switch_per_s"] = round((ctxt[-1][1] - ctxt[0][1]) / (ctxt[-1][0] - ctxt[0][0]), 1)

    # --- C-states (% of sampled time, summed over CPUs) --------------------
    idle_rows = [(r["t"], r["idle_abs"]) for r in rows if r.get("idle_abs")]
    if len(idle_rows) >= 2:
        (t_a, a), (t_b, b) = idle_rows[0], idle_rows[-1]
        dt = t_b - t_a
        ncpu = rows[-1].get("cpu", {}).get("ncpu") or 1
        res = {}
        for st, v in a.items():
            vb = b.get(st)
            if not vb:
                continue
            dt_us = vb["time_us"] - v["time_us"]
            res[v["name"] or st] = round(100.0 * dt_us / (dt * 1e6 * ncpu), 1)
        out["cstate_pct_of_all_cpu_time"] = res
        out["cstate_usage_per_s"] = {
            (b[st]["name"] or st): round((b[st]["usage"] - a[st]["usage"]) / dt, 1) for st in b if st in a
        }

    # --- processes ---------------------------------------------------------
    acc = {}
    for r in rows:
        for p in r.get("proc_top") or []:
            a = acc.setdefault(p["name"], {"cpu_s": 0.0, "pid": p["pid"], "rss_mb": 0})
            a["cpu_s"] += p.get("cpu_s") or 0.0
            a["rss_mb"] = max(a["rss_mb"], p.get("rss_mb") or 0)
    top = [kv for kv in sorted(acc.items(), key=lambda kv: -kv[1]["cpu_s"]) if kv[1]["cpu_s"] > 0][:12]
    total_cpu_s = sum(v["cpu_s"] for v in acc.values()) or 1.0
    out["top_procs_by_cpu_s"] = [
        {
            "name": n,
            "cpu_s": round(v["cpu_s"], 1),
            "share_of_measured_cpu_pct": round(100.0 * v["cpu_s"] / total_cpu_s, 1),
            "est_w_if_cpu_bound": (round(out["pkg_w"] * v["cpu_s"] / 3600.0 / (dur / 3600.0), 2) if out.get("pkg_w") else None),
            "rss_mb": round(v["rss_mb"]),
        }
        for n, v in top
    ]
    return out


def main(argv):
    path = argv[1] if len(argv) > 1 else "-"
    if path == "-":
        rows = json.load(sys.stdin).get("rows", [])
    else:
        rows = load(path)
    if not rows:
        print("no samples")
        return 1

    # tolerate repeated fetches: keep the first copy of each seq
    seen, dedup = set(), []
    for r in rows:
        k = (r.get("seq"), r.get("marker"))
        if k in seen:
            continue
        seen.add(k)
        dedup.append(r)
    rows = dedup

    windows, buf, label = [], [], "start"
    for r in rows:
        if r.get("marker"):
            if buf:
                windows.append((label, buf))
                buf = []
            label = r["marker"]
        else:
            buf.append(r)
    if buf:
        windows.append((label, buf))
    for lbl, rs in windows:
        print(json.dumps(window_stats(rs, lbl), indent=2))
    if len(windows) > 1:
        print(json.dumps(window_stats([r for r in rows if not r.get("marker")], "WHOLE RUN"), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
