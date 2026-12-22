# Pending changes

Rolling log of experiments, partial attempts, blocked work, and upcoming changes.

## In progress / queued

- [ ] NixOS 26.11 cleanup follow-ups:
  - Remove `modules/nixos/ash-guest.nix` eval-time patch once Ash drops
    `boot.initrd.systemd.enable = true` from `ash-guest-store.nix`.
  - Remove local `pkgs/pnpm_9.nix` and its `pnpm-9.15.9` insecure-package
    allowance once the pinned bb source/mobile versions move off pnpm 9.
  - Replace local `pkgs/rofi-pass-wayland.nix` if a maintained fork or
    replacement is packaged upstream.

- [ ] ThinkPad AMD false power-key wake/suspend loop:
  - Current live kernel reports `soc_button_array.use_low_level_irq = N`.
    `ACPI0011:00/gpio-keys` has `KEY_POWER` and wake enabled, with repeated
    `Lid opened` -> `Power key pressed short` -> suspend loops after resume.
  - Added `fr.powerManagement.socButtonArray.useLowLevelIrq`; public `fr`
    laptop defaults enable it, generating
    `options soc_button_array use_low_level_irq=1`.
  - After rebuild and reboot, verify
    `/sys/module/soc_button_array/parameters/use_low_level_irq` is `Y`, stop
    VMs/virtiofs users before testing, then retest lid suspend/resume.

- [ ] iron-proxy × ash — token injection on the Ash VM bridge:
  - Host package `packages.iron-proxy` (v0.49.0 source build with the
    expired-certificate cache patch from upstream PR #235, not in nixpkgs)
    and NixOS module `fr.iron-proxy` (tunnel listener on
    `192.168.127.1:8080`, MITM CA in `/var/lib/iron-proxy`, loopback high
    ports for the always-on http/https/metrics listeners to avoid Caddy on
    `:80`/`:443`). Verified end-to-end: inject mode and swap mode both
    deliver real secrets upstream with no secret leak in audit logs.
  - Guest side wired: `security.pki.certificateFiles` trusts the committed
    `modules/nixos/iron-proxy-ca.crt` (10y CA generated 2026-08-09), and
    `HTTP_PROXY/HTTPS_PROXY/ALL_PROXY=http://192.168.127.1:8080` with
    `NO_PROXY=localhost,127.0.0.1,::1,127.0.0.0/8,192.168.127.0/24,.ash.local,.ts.net,100.64.0.0/10`
    are set for both the system and Home Manager sessions. Nix-daemon and
    agent-auto-switch intentionally bypass the proxy (no system-wide env).
  - Live on the host: guest audit entries show
    `tunnel.target=httpbingo.org:443` allow/200 through MITM
    (guest 192.168.127.112), and the httpbingo.org `TEST_API_KEY` inject
    entry (commit 3f70c85) verified working — guest sees
    `Authorization: Bearer sk-test-verify-123` upstream and the audit shows
    the `injected` annotation.
  - GitHub swap rules map `proxy-gh-personal` and `proxy-gh-work` to
    `GITHUB_PERSONAL_TOKEN` and `GITHUB_WORK_TOKEN` for GitHub API requests.
  - Remaining: point agent tools (codex/opencode/gh) at placeholders (inject
    mode) or proxy tokens (swap mode) for the actual secrets to swap.
  - Open question: per-VM token isolation and whether to add an `allowlist`
    in warn mode for the free audit data.

- [ ] Package updater follow-ups:
  - `iron-proxy` now carries its expired-certificate cache fix upstream, so the
    `fetchpatch` in `pkgs/iron-proxy.nix` rejects once the version bumps past
    v0.49.0. Remove the patch (and add `passthru.updateScript`) before enabling
    it in the update workflow.
  - `tron-wallet-cli` and `tron-wallet-cli-java` pin `src.rev` to a commit
    hash, so nix-update cannot derive a tag; convert them to tag-based
    `fetchFromGitHub` or write a custom update script that resolves
    `wallet-cli-<version>` to a commit.
  - `bb-android-*` cannot refresh its Gradle `mitmCache` yet: the generated
    `fetch-deps.sh` writes into the read-only flake source instead of the
    checkout, so keep its version and `pnpmDeps`/`android-deps.json` in step
    manually.
  - `takopi` updates the application but not its pinned `sulguk` Python
    dependency; check that pin when the Telegram API layer changes.

- [ ] hints follow-up — unresolved issues:
  - Electron/Chromium still need `--force-renderer-accessibility`; `ACCESSIBILITY_ENABLED=1` alone is not enough, and `~/.config/electron-flags.conf` is not honored by Nixpkgs Electron wrappers.
  - Signal works with AT-SPI only when launched with `--force-renderer-accessibility`; normal launch falls back to noisy OpenCV hints.
  - Kitty likely cannot expose useful AT-SPI hints; prefer kitty-native `kitten hints`.
  - OpenCV fallback produces hundreds of poor hints in unsupported apps; decide whether to disable or tune it.
  - Still need a GTK sanity test (`pavucontrol`, `nautilus`, etc.) to confirm the AT-SPI setup is sound.
  - The AT-SPI warning `Unknown object '/org/a11y/atspi/cache'` remains; unclear if harmful.
  - Overlay debounce is currently a `0.25s` workaround for launch-key leakage.

- [ ] agent `bb-app` switch to llm-agents.nix package:
  - `homeConfigurations.agent` now sets `agentUseBbSource = false` and
    `bbPackageOverride = inputs.llm-agents.packages.${system}.bb-app`
    (0.45.0, cached) instead of the locally built `pkgs.bbSource` (0.43.0),
    matching the agent-microsandbox variants.
  - Verified: `homeConfigurations.agent` evaluates and its
    `home.activationPackage` builds; generated `bb-app.service` runs
    `bb-app-0.45.0 --server-bind-host 0.0.0.0` and the profile no longer
    references `bb-source-0.43.0`. Provider CLIs (`pi` in
    `~/.nix-profile/bin`, `codex`/`opencode` in `/run/current-system/sw/bin`)
    remain on the service's base PATH.
  - Known caveat: the npm `bb-app` does not carry
    `pkgs/bb/patches/non-posix-shell-path-probe.patch`. The agent's systemd
    user env has `SHELL=/run/current-system/sw/bin/nu`, so the host-daemon's
    user-shell PATH probe fails and falls back to the inherited PATH after a
    warning. Confirm no terminal/env regressions before dropping the source
    package; if needed, resolve non-POSIX login shells to `/bin/sh` for the
    probe without changing the spawned terminal shell.
  - Not yet applied live: switching would restart `bb-app.service` and drop
    the running server session; the boot-time `agent-home-switch` will pick it
    up on the next rebuild/reboot.
