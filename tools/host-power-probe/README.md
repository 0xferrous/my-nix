# host-power-probe

Read-only power telemetry for a Linux laptop, exposed as a tiny HTTP API so an
agent in a VM can *look* at the host without being able to *do* anything on it.

Single file, Python standard library only. Nothing to install, nothing written
to disk, no daemon, no config.

## Run it (on the host)

```bash
cd /path/to/my-nix/tools/host-power-probe

# unprivileged: battery, backlight, thermals, PCI/USB runtime power, processes
python3 host-power-probe.py --bind 192.168.127.1 --port 8787

# if python3 is not in PATH (NixOS without it installed):
nix run nixpkgs#python3 -- host-power-probe.py --bind 192.168.127.1 --port 8787

# with the GPU/observed-tool extras, and the optional bounded CPU load test
nix run nixpkgs#python3 -- host-power-probe.py --bind 192.168.127.1 --port 8787 \
    --with-tools --allow-load
```

It prints something like:

```
host-power-probe v1
  listening   http://192.168.127.1:8787  (interval 2.0s, 6.0h window)
  token       3f0c…(32 hex chars)
  static      http://192.168.127.1:8787/v1/static?t=3f0c…
  ...
```

Paste the token line back to the agent and leave it running.

Stop it with **Ctrl-C**, or `curl "http://192.168.127.1:8787/v1/quit?t=TOKEN"`.

### If the agent cannot connect

`--bind 192.168.127.1` is the VM bridge address: it is not exposed on Wi-Fi, but
the host firewall can still drop the packets. Find the interface and allow the
port for it:

```bash
ip -br a | grep 192.168.127.1          # e.g. ash-br, virbr0, br-…
sudo iptables -I nixos-fw -i <iface> -p tcp --dport 8787 -j nixos-fw-accept
# or, permanently, in the NixOS config:
#   networking.firewall.interfaces."<iface>".allowedTCPPorts = [ 8787 ];
```

You can check it yourself before handing over the token:

```bash
curl "http://192.168.127.1:8787/v1/ping"          # 403 = up and asking for a token
```

## What it is allowed to do

- **Reads files only.** Battery, RAPL/powercap, cpufreq, cpuidle, thermal,
  backlight, `/proc`, `/sys/bus/{pci,usb}`, `/sys/class/scsi_host`.
- **No request reaches a shell, a command line, or a path of the client's
  choosing.** Routes are a fixed dictionary; the only variable inputs are
  integers (`since`, `limit`, `cpu`, `seconds`) and a 200-character label.
- `--with-tools` adds three fixed-argv readers, nothing else: `nvidia-smi
  --query-gpu=…`, `journalctl -b -k -n N --no-pager` (falls back to `dmesg -T`),
  and `powertop --time=N --csv=-` (measurement only, never `--auto-tune`). The
  kernel log can contain anything your kernel printed, so read it yourself if
  that matters to you.
- `--allow-load` (off by default) enables `/v1/load?cpu=N&seconds=S`: N copies of
  the probe itself (multiprocessing `spawn`), each running pure integer
  arithmetic, capped at the CPU count and 900 s, used to get a wattage at a
  known load. No shell, no command line, no third-party binary; they exit by
  themselves when the timer runs out.
- Binds to one bridge address, not `0.0.0.0`, and demands a random 128-bit
  token on every request except `/v1/ping`.
- Holds samples in memory only (default 6 h at 2 s). Nothing is written to disk
  unless you ask for `--record FILE`.

## Endpoints

| Endpoint | What it returns |
|---|---|
| `/v1/ping` | liveness, version, what is enabled, sample count |
| `/v1/static` | hardware, battery identity/health/cycle count/charge thresholds, governor, EPP, platform profile, `mem_sleep`, display controllers + runtime power, USB/SATA power policy, suspend stats, backlight caps, nvidia-smi if enabled |
| `/v1/once` | one live sample, right now |
| `/v1/series?since=N&limit=M` | the accumulated samples, oldest first, plus `next` |
| `/v1/mark?label=TEXT` | drop an annotation into the series (for A/B windows) |
| `/v1/load?cpu=N&seconds=S` | start the bounded load test (needs `--allow-load`) |
| `/v1/processes?state=D&name=TEXT` | live process table with state, ppid, wchan, cmdline — names the task that refuses to freeze |
| `/v1/upower-history?kind=charge\|rate` | UPower's recorded history from `/var/lib/upower/*.dat`, for finding a past drain event |
| `/v1/kernel-log?lines=N` | this boot's kernel messages, suspend/resume and ACPI included (needs `--with-tools`) |
| `/v1/powertop?seconds=N` | one measurement-only `powertop --time=N --csv=-` run, 10–60 s (needs `--with-tools`; root for the useful columns) |
| `/v1/quit` | stop |

Every request except `/v1/ping` needs `?t=TOKEN` or `X-Probe-Token: TOKEN`.

### What one sample contains

```
t, mono, uptime_s, boot_id            wall/monotonic clock, so gaps (sleep) show up
bat.bats[]                            status, energy_uwh, full_uwh, power_uw,
                                      voltage_uv, current_ua, capacity_pct, temp_c
bat.ac_online
rapl_uj{package-0,dram,psys,…}        cumulative µJ (null unless readable)
cpustat{busy_abs,total_abs,…}         cumulative /proc/stat ticks
cpu{khz_avg,khz_max,khz_min,gov,epp,profile,ncpu}
thermal{zone: °C}, hwmon_power{…uW}   GPU/NVMe power where hwmon has it
backlight{name:{brightness,actual,max}}
pci[{addr,driver,runtime_status,control}]   display controllers incl. dGPU wake state
usb{auto,on,on_names}, irq_abs{source:count}
proc_top[{pid,name,cpu_pct,cpu_pct_of_machine,cpu_s,rss_mb}]   top 10 by CPU
idle_abs{state:{name,time_us,usage}}  C-state residency, every 10th sample
load{id,cpu,until,active}             while a load test runs
```

Deltas are left to the client on purpose: cumulative counters survive a missed
poll, and the analysis decides the window.

## Modes

```bash
# one snapshot to stdout, no server, no listening socket
python3 host-power-probe.py --once --json-static

# sample to a JSONL file for N seconds, no server
python3 host-power-probe.py --record /tmp/power.jsonl --duration 1800
```

Useful flags: `--interval 2` (sampling period), `--window 21600` (seconds of
samples kept), `--no-token`, `--quiet`, `--verbose`.

## A typical session

```bash
# in one terminal, leave it running
nix run nixpkgs#python3 -- host-power-probe.py --bind 192.168.127.1 --port 8787 --with-tools --allow-load

# annotate what you are about to do, so the analysis can split the timeline
curl -s "http://192.168.127.1:8787/v1/mark?label=idle-on-battery&t=TOKEN"
```

`analyze.py` (agent-side, not needed on the host) turns the series into
per-window watts, the RAPL split, C-state residency, and a per-process
attribution.

## Cost of the probe itself

~1–2 % of one core at `--interval 1`, ~0.5–1 % at the default 2 s, 30 MB RSS;
it appears in its own `proc_top`, so it is easy to subtract. Use
`--interval 5` for hour-long runs.
