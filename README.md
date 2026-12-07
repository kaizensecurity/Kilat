# Kilat

A minimal, open-source client for the 1.1.1.1 consumer VPN service — the
same service-side routing as the official (~580 MB) app, built on the
MASQUE transport, in **28 KB of bash** plus two small engines. macOS and
Linux. Official-style menu bar panel on macOS, first-class CLI everywhere.

```
  ┌─────────────────────────────┐
  │           K I L A T         │
  │                             │
  │            ( ⏻ )            │   ← one tap: system-wide VPN
  │                             │
  │        Connected            │
  │   104.28.237.48 · SIN ·     │
  │        warp on              │
  └─────────────────────────────┘
```

---

## Why Kilat instead of the official app

Measured on the same machine (Apple silicon, Wi-Fi, SIN edge, Dec 2026):

| | official app | **Kilat** |
|---|---|---|
| Disk footprint | **~580 MB** (503 app + 69 system data + ~78 logs) | **12.5 MB** proxy · **~88 MB** TUN |
| Always-running components | launchd daemon + PacketTunnel **system extension** + auto-updater | **nothing** until you run `up` |
| Kernel / extension | system extension (kernel-adjacent, separately approved) | none — plain user-space `utun` |
| Telemetry | Sentry, crash reporting, update pings | **none** — only the VPN service + self-check |
| Source | closed | open, auditable in an afternoon |
| Platforms | macOS / Windows / mobile | **macOS + Linux**, one CLI |
| State after a session | ~78 MB of logs | < 100 KB state dir |
| Connect time (cold) | ~48 s (daemon + extension + handshake) | **< 1 s** (h3 tunnel in 464 ms) |
| Reversibility | opaque (system extension owns routes) | every route/DNS/proxy change is saved and restored by `down` |
| Your identity | bound to the app's device store | anonymous device, key 600-locked in `~/.config/kilat` |

What that means in practice:

1. **45× less disk, and it isn't running when you're not.** The official
   client keeps a privileged daemon and a system extension resident,
   whether or not you're connected. Kilat owns no daemon, no extension,
   no updater: `kilat down` and the machine is exactly as before.
2. **You can read everything it does to your network.** The whole
   "system" is one 28 KB script: the `/32` bypass route it adds for the
   edge, the catch-all routes sing-box installs, the DNS and proxy
   settings it changes — all visible in `kilat status`, all undone by
   `kilat down` from a saved snapshot.
3. **Nothing phones home.** No telemetry, no crash reporting, no
   update pings, no analytics. Grep the source: the only outbound calls
   are device registration and the `cdn-cgi/trace` self-check.
4. **Your key never leaves the machine**, mode 600, outside the repo,
   outside any bundle. The registration is anonymous by design.
5. **Linux is a first-class citizen.** The official client has no Linux
   build; Kilat's CLI is identical on both platforms and verified
   end-to-end in a container (see Testing).
6. **You control the version.** No forced auto-update; engines are
   pinned with sha256 checksums in `fetch-engines.sh`.

### Honest trade-offs (know before switching)

- **Unofficial.** The service already broke unofficial WireGuard once;
  a future API change can break Kilat too. The fix is small (engine
  pins) but it is maintenance, not a promise.
- **Single-stream TUN throughput** measured lower than the official
  app's optimized PacketTunnel on the test machine (≈1.4 MB/s vs
  ≈4.5 MB/s on a 2 MB single-connection probe). Proxy modes match or
  beat the official (3.7–5.2 MB/s); multi-stream real-world traffic is
  not limited the same way.
- No Teams/MDM/Zero Trust management, no in-app WARP+ purchase flow
  (binding an existing license key works: `kilat license <key>`).
- The GUI is macOS-only (AppKit); Linux is CLI-first by design.
- No auto-update — by choice (see point 6 above).

---

## Requirements

- **macOS 13+** (Apple silicon or Intel; arm64 binaries pinned for
  Apple silicon, both engine sets available for Intel)
- **Linux** — any distro with `curl`, `jq`, `openssl`, `iproute2`;
  root only for TUN mode (`sudo`, or the systemd unit below)
- Engines are **fetched, not bundled**: `./fetch-engines.sh` downloads
  [usque](https://github.com/Diniboy1123/usque) (MIT) and
  [sing-box-lx](https://github.com/Leadaxe/sing-box-lx) (GPL-3.0) from
  upstream releases and verifies sha256 per platform.

## Install

```bash
git clone https://github.com/<you>/kilat && cd kilat
./fetch-engines.sh                                  # engines + checksums
ln -s "$PWD/kilat" /opt/homebrew/bin/kilat          # macOS
# ln -s "$PWD/kilat" /usr/local/bin/kilat           # Linux (or add to PATH)
kilat register                                      # one-time, anonymous
kilat up                                            # system-wide VPN
kilat trace                                         # warp=on = you're through
```

Optional GUI (macOS):

```bash
cd kilat/gui
rm -rf Kilat.app && mkdir -p Kilat.app/Contents/MacOS
cp Info.plist Kilat.app/Contents/Info.plist
swiftc -O -target arm64-apple-macos14.0 -o Kilat main.swift
mv -f Kilat Kilat.app/Contents/MacOS/Kilat
codesign --force --sign - Kilat.app
open Kilat.app
```

The app is ad-hoc signed; keep the bundle where you put it (moving it
breaks Start-at-Login, which is registered by bundle path).

---

## Guide — macOS

### The menu bar panel

- **Globe icon** in the menu bar: bright = connected, dim = disconnected.
- **Left-click the globe** — opens/closes the panel.
- **Big circular button** — connect / disconnect. TUN mode pops the
  macOS admin prompt once (creating `utun` + routes needs root); proxy
  modes never prompt.
- **Right-click / control-click the globe** (or the gear in the panel) —
  menu: Connect/Disconnect, **Mode** submenu, 1.1.1.1 DNS, Check Trace,
  Start at Login, **About Kilat**, Quit.
- The panel shows live status and your egress IP / colo via
  `kilat ipinfo` (refreshed while connected).
- Closing the window does **not** quit the app (menu bar app); Quit is
  in the menu or the panel's power icon.
- If the official app is also running, the panel shows a non-blocking
  notice — they can coexist, but there's no reason to.

### CLI

```bash
kilat register                 # create your anonymous device (one-time)
kilat up                       # system-wide TUN (default; admin prompt)
kilat up --mode http           # proxy-only, no root (http | socks | l4-http | l4-socks)
kilat up --mode http --dns     # also point system DNS at 1.1.1.1
kilat up --mode tun --no-dns   # TUN but keep your own DNS
kilat trace                    # ip / warp= / colo through the active transport
kilat status                   # account + tunnel + traces, one shot
kilat down                     # stop; restores routes / DNS / proxy exactly
```

## Guide — Linux

Identical commands; no GUI (the panel is macOS/AppKit).

```bash
sudo kilat up                  # TUN: needs root for utun + routes
kilat up --mode http           # proxy: no root at all
export https_proxy=http://127.0.0.1:18080 http_proxy=http://127.0.0.1:18080
```

System integration is best-effort and automatic:

- **DNS** — with `systemd-resolved`: `resolvectl` per-link DNS is set to
  1.1.1.1 on `up` and reverted on `down`. On plain systems with a
  regular `/etc/resolv.conf`, it is rewritten with a backup and restored
  on `down`. Symlinked resolv.conf (systemd/networkd-managed) is never
  touched — use TUN and let the in-tunnel resolver handle it.
- **System proxy (GNOME)** — `gsettings` manual proxy on `up`, restored
  on `down`. Other desktops: export the env vars above.

Persistent TUN at boot (systemd):

```ini
# /etc/systemd/system/kilat.service
[Unit]
Description=Kilat VPN (MASQUE TUN)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/kilat up --no-dns
ExecStop=/usr/local/bin/kilat down

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl enable --now kilat     # up at boot
sudo systemctl stop kilat             # down
```

(`--no-dns` keeps distro DNS config untouched; the in-tunnel resolver
still handles everything that matters. Drop it if you want system DNS
moved into the tunnel too.)

---

## Modes

| mode | root | coverage | notes |
|---|---|---|---|
| `tun` (default) | yes | **system-wide** — every app, every protocol, DNS in tunnel | the official-app equivalent |
| `http` / `l4-http` | no | apps honoring system/env proxy | `l4-http`: TCP-only, measurably faster |
| `socks` / `l4-socks` | no | apps you point at `socks5://127.0.0.1:1088` | `l4-socks`: TCP-only, faster |

## Commands

```
kilat register              create a VPN identity (--force for a new one)
kilat up [--mode M] [opts]  start the VPN   opts: --port N --dns --no-dns
                               --no-system-proxy
kilat down                  stop, restore routes / DNS / proxy
kilat status                account + tunnel + traces in one shot
kilat state                 fast offline JSON state (GUI polling)
kilat ipinfo                egress ip/colo/warp JSON (GUI polling)
kilat trace [--direct]      trace through the active transport / direct
kilat account               account details (type, paid tier, license)
kilat license <key>         bind an existing paid-tier license key
kilat verify                pre-flight checks (engines, device, network)
```

## How it works

1. `register` — usque enrolls an anonymous device with the service via
   the public client API; a P-256 keypair lands in
   `~/.config/kilat/usque-config.json` (mode 600).
2. `up` (tun) — kilat converts the device credentials into a sing-box
   `masque` outbound, adds a `/32` bypass route for the edge through
   your physical gateway (**without it the tunnel swallows its own
   handshake and deadlocks** — the one truly non-obvious trick in here),
   starts sing-box, fires a probe packet (sing-box dials lazily on first
   tun traffic), waits for `tunnel established`, sets system DNS, and
   self-checks `warp=on`.
3. `up` (proxy) — usque listens on 127.0.0.1; system proxy/DNS snapshot
   saved for exact restore.
4. `down` — stops the engine, removes the bypass route, restores DNS and
   proxy from the snapshot in `runtime.json`.

## Security & privacy

- Your VPN identity is yours alone; nothing is shared with the official
  app, and nothing of the author's is in this repo.
- Secrets live only in `~/.config/kilat/` (mode 600), outside the repo.
  Never paste `usque-config.json` or `singbox.json` anywhere.
- No telemetry, no analytics, no third-party endpoints. The only
  outbound calls: device registration/account (service API) and the
  `cdn-cgi/trace` self-check.
- Engines are fetched from upstream and checksum-verified per platform;
  this repo redistributes neither binary (sing-box is GPL-3.0).
- Root is needed **only** for TUN mode.

## Testing

Both platforms are verified end-to-end, not just "should work":

- **macOS**: register → tun up → h3 tunnel 464 ms → system-wide trace
  `warp=on` → `dig @1.1.1.1` through tunnel → clean teardown with routes
  and DNS restored. Proxy cycle likewise.
- **Linux**: `tests/e2e-linux-docker.sh` runs the whole matrix in a
  privileged container (engine fetch + sha256 verify → proxy mode
  `warp=on` → TUN mode: tunnel established, DNS in tunnel, trace
  `warp=on`, routes correct, clean teardown). Last run:
  `LINUX_E2E_OK` on ubuntu 24.04 / linux-arm64.

## Troubleshooting

- **`up` says port in use** — `kilat up --port 28080`, or `lsof -nP -iTCP:18080`.
- **Trace shows no `warp=`** — first MASQUE connection can take seconds;
  check `~/.config/kilat/usque.log` / `singbox.log`.
- **TUN up but no traffic** — check `~/.config/kilat/singbox.log`; the
  endpoint `/32` bypass is added at up / removed at down; `kilat down &&
  kilat up` resets everything.
- **`ping 1.1.1.1` works but trace says `warp=off`** — that ping is
  direct anycast to a nearby PoP, not the tunnel; trust `kilat trace`.
- **An app ignores the proxy** — expected in proxy mode for UDP-only or
  proxy-hardcoded software; use TUN.
- **System proxy left on after a crash** — `kilat down` restores it; if
  `runtime.json` is gone, restore manually (macOS: System Settings →
  Wi-Fi → Details → Proxies).
- **Engines break after an upstream change** — bump the versions +
  sha256 table in `fetch-engines.sh`.

## Removing the official app (~580 MB)

```bash
osascript -e 'quit app "Cloudflare WARP"'
sudo rm -rf "/Applications/Cloudflare WARP.app" "/Library/Application Support/Cloudflare"
rm -rf ~/Library/Logs/Cloudflare \
       ~/Library/Caches/com.cloudflare.1dot1dot1dot1.macos \
       ~/Library/Caches/SentryCrash/"Cloudflare WARP" \
       ~/Library/WebKit/com.cloudflare.1dot1dot1dot1.macos \
       ~/Library/HTTPStorages/com.cloudflare.1dot1dot1dot1.macos \
       ~/Library/HTTPStorages/com.cloudflare.1dot1dot1dot1.macos.binarycookies \
       ~/Library/Preferences/com.cloudflare.1dot1dot1dot1.macos.plist
# reboot to clear the leftover PacketTunnel system extension + helpers
```

## Uninstalling Kilat

```bash
kilat down
rm /opt/homebrew/bin/kilat        # or /usr/local/bin/kilat
rm -rf ~/workspace/kilat ~/.config/kilat
```

## License & credits

MIT — see [LICENSE](LICENSE). Third-party engines fetched separately:
usque (MIT), sing-box-lx (GPL-3.0).

**Built by Kaizen** — [https://x.com/overflow_kaizen](https://x.com/overflow_kaizen)
