# lan-mouse on the Steam Frame

## What this is

This branch (`frame`) builds lan-mouse 0.11.0 for the Valve Steam Frame (aarch64) and adds one input
backend, `uinput`. With it, the laptop's keyboard and mouse can control the Frame. The laptop runs the
stock lan-mouse 0.11.0 from pacman, and the network protocol is unchanged.

Status (2026-12-08):

- The Frame runs lan-mouse as a systemd user service. It listens on UDP 4242 and uses the uinput backend.
- On the Frame, input injected by lan-mouse reaches the running gamescope (VR) session. Pointer motion,
  scroll and keys were measured on DISPLAY :0.
- The laptop has a client entry for the Frame (id 1, position left). Laptop to Frame works end to end:
  pointer measured on the Frame, keyboard and the release bind confirmed by the user in a Chrome app.
- The Steam UI itself does not react in the VR session (platform behaviour, see "Limits and unknowns").
- There is no clipboard sharing (lan-mouse does not have it).
- Not tested yet: the Plasma session, survival of a reboot, games on DISPLAY :1. See "End-to-end
  results" and "Limits and unknowns".

## How the Frame is reached

- The Frame is in Developer Mode, with SSH enabled for user `steamos` (uid 1000, home `/home/steamos`).
- Login uses SSH key authentication from the laptop: `ssh steamos@frame`.
- Hostname `frame`, IP `192.0.2.33` (Wi-Fi). There is no Tailscale yet, so it works only on the home LAN.
- The name `frame` does not always resolve on the laptop. Then use the IP and keep the host-key check:

  ```fish
  ssh -o HostKeyAlias=frame steamos@192.0.2.33
  ```

- No step needs root on the Frame. Everything is installed under `/home/steamos`.

## Recon summary

- SteamOS 0.5.9, variant `vr`, kernel 7.2.0, aarch64, glibc 2.43.
- `libX11.so.6`, `libXtst.so.6` and `libei.so.1` (1.5.0) are present.
- Session: gamescope with the OpenVR backend (`gamescope --backend openvr`), started by sddm autologin
  as `steamos`, with SteamVR on top.
- There are two Xwayland servers: DISPLAY `:0` is the Steam UI, `:1` is for games.
- Session environment: `XDG_RUNTIME_DIR=/run/user/1000`, `GAMESCOPE_WAYLAND_DISPLAY=gamescope-0`,
  `LIBEI_SOCKET=gamescope-0-ei` (socket `/run/user/1000/gamescope-0-ei`), `XDG_CURRENT_DESKTOP=gamescope`.
- The session's xdg-desktop-portal has no `org.freedesktop.portal.RemoteDesktop` and no `InputCapture`.
- `/dev/uinput` is writable by `steamos` (ACL), and `steamos` is in group `input`.
- firewalld zone `public` on wlan0 already allows 1024-65535/udp and tcp, so port 4242 is open.
- A Plasma Wayland session (kwin_wayland, xdg-desktop-portal-kde) is installed but was not running.

## What was tested, and why uinput

All tests ran in the gamescope session. To measure, I read the pointer position and the XInput2 raw
events, including the source device, on `:0` and `:1` (`scripts/frame/xstate.py`,
`scripts/frame/watch-input.sh`).

| Backend | Result |
|---|---|
| `wlroots` (stock) | Fails: `wlr-virtual-pointer-unstable-v1 not supported` (gamescope does not offer it). |
| `libei` (stock, through the portal) | Fails: `A portal frontend implementing org.freedesktop.portal.RemoteDesktop was not found`. |
| `xdp` (stock RemoteDesktop portal) | Fails: same portal error. |
| `x11` (stock XTEST on `:0`) | Pointer moves on `:0`, and the events go through gamescope's EIS socket. It depends on Xwayland `:0` and asks for a portal permission under Plasma. Keys and scroll were not tested. |
| Direct libei on `gamescope-0-ei` (probe, no portal) | Works: exact +100,+50 motion, scroll and Shift. |
| uinput virtual device (probe) | Works: same result as direct libei. |

Direct libei and uinput both worked. I chose uinput because it does not depend on the compositor:
gamescope, KWin (Plasma) and other compositors all read evdev devices through libinput. It needs no
portal and shows no permission prompt, and `steamos` can already write `/dev/uinput`.

## The patch

The change adds code only; the existing backends and the protocol are unchanged.

- `input-emulation/src/uinput.rs`: new backend. It creates the virtual device "lan-mouse virtual input"
  and sends relative motion (keeping sub-pixel remainders), buttons, keys (evdev codes) and scroll
  (hi-res plus notches). It advertises keys 1..255 and mouse buttons only, so udev tags it both
  `ID_INPUT_MOUSE` and `ID_INPUT_KEYBOARD`. With the extended key codes (0x160 and up) it was tagged
  keyboard only.
- `input-emulation/src/lib.rs`, `error.rs`, `build.rs`, `Cargo.toml`: wiring for the `Backend::Uinput`
  variant and the `uinput` feature (adds a `libc` dependency).
- `src/config.rs`, `build.rs`, `Cargo.toml`, `Cargo.lock`: lan-mouse feature `uinput_emulation` and the
  config value `emulation_backend = "uinput"` (also `--emulation-backend uinput`).
- `input-emulation/examples/uinput_smoke.rs`: smoke test through the same code path the daemon uses.
- uinput is not in the default features. `scripts/build-frame.sh` turns it on. Auto-detection tries it
  last, before `dummy`.

## Build, deploy, test

Run these on the laptop, in the repo:

```fish
scripts/build-frame.sh     # Docker, Debian bullseye; writes dist/frame/lan-mouse (glibc >= 2.30, aarch64)
scripts/deploy-frame.sh    # copies the binary, tools, config (only if absent) and unit; restarts the unit if enabled
scripts/test-frame.sh      # read-only checks, one PASS/FAIL line each
scripts/test-frame.sh --interactive   # plus: move the pointer across the left edge within 30 s
```

All three take an optional host argument (default `steamos@frame`). If the name does not resolve:

```fish
env SSH_OPTS="-o HostKeyAlias=frame" scripts/deploy-frame.sh steamos@192.0.2.33
```

`test-frame.sh` falls back to `192.0.2.33` by itself. To overwrite the Frame's config with
`frame/config.toml`, run `env FORCE_CONFIG=1 scripts/deploy-frame.sh`.

## Frame side

Files under `/home/steamos`:

- `~/.local/bin/lan-mouse`: the binary.
- `~/.config/lan-mouse/config.toml`: copy of `frame/config.toml`. It sets port 4242,
  `emulation_backend = "uinput"`, `capture_backend = "dummy"`, and the laptop's fingerprint authorised.
- `~/.config/lan-mouse/lan-mouse.pem`: the Frame's own certificate, generated on first start.
- `~/.config/systemd/user/lan-mouse.service`: copy of `frame/lan-mouse.service`. It runs
  `lan-mouse daemon` with `Restart=on-failure`, and is wanted by and part of `graphical-session.target`.
- `~/.local/share/lan-mouse-frame/`: measurement tools and probes, not needed at runtime.

The unit starts with `graphical-session.target`, which the gamescope session requires at boot.
`gamescope-session.target` has `Requires=` and `BindsTo=graphical-session.target`, and the target went
active at session start (11:58:08 on 2026-12-08). Plasma uses the same target.

Commands, run on the Frame (`ssh steamos@frame`; SteamOS's default shell is bash):

```bash
systemctl --user status lan-mouse.service
journalctl --user -u lan-mouse.service -f        # live log
systemctl --user restart lan-mouse.service
systemctl --user enable --now lan-mouse.service  # once, on a fresh install
```

From the laptop, without logging in:

```fish
ssh steamos@frame systemctl --user status lan-mouse.service
ssh steamos@frame journalctl --user -u lan-mouse.service -n 50 --no-pager
```

## Laptop side

`~/.config/lan-mouse/config.toml` has this client, which is managed by chezmoi:

```toml
[[clients]]
hostname = "frame"
ips = ["192.0.2.33"]
port = 4242
position = "left"
```

```fish
lan-mouse cli list           # id 1 = frame
lan-mouse cli activate 1     # enable: the pointer goes to the Frame when it crosses the left screen edge
lan-mouse cli deactivate 1   # disable
```

- The connection is made only when the pointer crosses the left edge of the laptop screen.

### Getting the pointer back to the laptop

Pushing the pointer back over the Frame's right edge does **not** return it, because the Frame has no
capture backend in gamescope (see "Limits and unknowns"). There are two ways back:

1. Press the release bind on the **laptop** keyboard: **left Ctrl + left Shift + left Super (Meta) +
   left Alt**, all four held together. The laptop takes the pointer back at once, and client 1 stays
   active, so the next crossing of the left edge goes to the Frame again.
2. Or turn the client off from a laptop terminal:

   ```fish
   lan-mouse cli deactivate 1   # pointer stays on the laptop; crossing the left edge does nothing
   lan-mouse cli activate 1     # turn it back on later
   ```

3. Or use the DankBar widget (see below).

### DankBar widget

The `lanMouse` plugin (`~/.config/dms/plugins/lanMouse`, v1.2.0, chezmoi-managed) shows one mouse icon
in the bar: highlighted when at least one client is active, grey when all are off, red when the service
is down. Left-click opens a menu with one row and one switch per client (karr, frame). Right-click
restarts `lan-mouse.service`.

### Chezmoi drift

lan-mouse 0.11.0 rewrites its own config file on every activate and deactivate. It drops comments and
writes `activate_on_startup = true` for an active client. The chezmoi source is therefore stored in the
form lan-mouse writes, with no comments and both clients off at login. `chezmoi diff
~/.config/lan-mouse/config.toml` is empty while both clients are off and shows the
`activate_on_startup = true` line while one is on. Do not `chezmoi re-add` the file while a client is
on, or that client becomes active at every login.

## Fingerprints (lan-mouse 0.11.0)

- The laptop connects as a DTLS client and does not verify the Frame's certificate
  (`insecure_skip_verify` in `src/connect.rs`).
- The Frame, as the listener, accepts only client certificates listed in its `[authorized_fingerprints]`.
  So **the Frame authorises the laptop**. The laptop does not need the Frame's fingerprint.
- Laptop fingerprint, authorised on the Frame:
  `<laptop-fingerprint>`
- Frame fingerprint: `<frame-fingerprint>`
- A fingerprint is the SHA-256 of the certificate DER, in lowercase hex with colons:

  ```fish
  openssl x509 -in ~/.config/lan-mouse/lan-mouse.pem -outform DER | sha256sum
  ```

- If the laptop's certificate changes, update `frame/config.toml`, then run
  `env FORCE_CONFIG=1 scripts/deploy-frame.sh`.

## Limits and unknowns

- **Frame to laptop does not work in gamescope.** Gamescope has no InputCapture portal and no
  layer-shell, so the Frame cannot capture its own input. The Frame config uses `capture_backend = "dummy"`.
  This also means pushing the pointer back over the edge does not return it to the laptop. Use the
  release bind (see "Getting the pointer back to the laptop").
- **The Steam UI itself does not react; apps such as the Chrome app do.** Measured on 2026-12-08:
  - In this VR session, Steam draws its UI (`valve.steam.gamepadui.*`, keyboard, notifications) as
    SteamVR overlays. Their X windows on `:0` belong to `steamwebhelper` and are not in gamescope's
    focusable list: `GAMESCOPE_FOCUSABLE_WINDOWS = 67108867` is the Chromium window `0x4000003` only.
  - gamescope delivers its seat's pointer and keyboard to its focused X window only. XInput2 shows every
    injected Motion, Button and Key event with `child 0x4000003`. That holds for uinput and for gamescope's
    EIS socket (`LIBEI_SOCKET`) alike, so switching backends would not help.
  - The Steam overlays take input from SteamVR (controllers and laser pointer), not from X.
  - A physical USB mouse or keyboard goes through the same gamescope seat, so it is expected to behave the
    same way. That is expected, not tested.
  - What could change it: use the Steam UI from the Plasma desktop session (untested), or drive the
    SteamVR overlays directly. The latter needs an OpenVR driver or an overlay-input client: a large
    piece of work outside lan-mouse.
- **Plasma session: untested.** uinput should work there (KWin reads it through libinput), and KWin may
  apply pointer acceleration to it.
- **Reboot survival: observed on 2026-12-08** (see "End-to-end results"). The unit is enabled on a target that the session reaches at boot, so it
  starts by itself.
- **Games on DISPLAY :1, and what the VR dashboard shows: untested.** Input goes to gamescope's focused
  window. During the tests only `:0` had a window.
- **SteamOS updates** replace the root filesystem and keep `/home`. The install lives entirely in
  `/home/steamos`, so it is expected to survive an update. Not yet observed.
- **Issue #262 (ICMP / port-unreachable behaviour)** was a problem with Windows peers. It has not been
  seen here.
- Keys: lan-mouse sends evdev key codes and the Frame applies its own keyboard layout. Shift was
  measured; typing in a Chrome app was confirmed by the user. The layout applied is the Frame's, not the
  laptop's.
- **No clipboard sharing.** lan-mouse 0.11.0 carries pointer and keyboard events only (the upstream
  README lists clipboard support as not done). Ctrl+C / Ctrl+V are forwarded as keys, so copy and paste
  works between apps on the Frame, not between the laptop and the Frame.
- **Returning over the edge** was not implemented. In 0.11.0 the Frame would have to send one
  `Leave` message when its pointer is pushed past the edge facing the laptop. Estimate: an opt-in X11
  capture backend on `:0` (XI_RawMotion plus XQueryPointer, about 80 px of outward push to trigger),
  roughly 200 to 250 lines plus about 30 of wiring and a new `libXi.so.6` dependency. Games on `:1`
  would not be covered.
- **No Tailscale on the Frame.** It is reachable on the home LAN only.
- **No `frame` entry in `~/.ssh/config`.** Scripts use `steamos@frame` and fall back to the IP.

## Troubleshooting

- **`frame` does not resolve** ("Could not resolve hostname"): use the IP, as shown above. Check with
  `ping 192.0.2.33`.
- **Headset asleep**: Wi-Fi may be off or slow. SSH and lan-mouse time out, and the first ping can be
  lost or take about 1 s. Wake the headset and retry.
- **Unit not running**: `ssh steamos@frame systemctl --user status lan-mouse.service`. If it is disabled
  or inactive, run `ssh steamos@frame systemctl --user enable --now lan-mouse.service`. Read the log
  with the journalctl command above.
- **uinput permission** (`/dev/uinput: Permission denied` in the log): check
  `ssh steamos@frame 'ls -l /dev/uinput; getfacl /dev/uinput; id'`. `steamos` must be in group `input`
  or have an ACL entry. Fixing that needs root, which this setup avoids.
- **Pointer or keys do nothing in the Steam UI but work in an app**: expected in the VR session. See
  "The Steam UI itself does not react" under "Limits and unknowns".
- **Stuck on the Frame, cannot get back**: press left Ctrl+Shift+Super+Alt on the laptop, or run
  `lan-mouse cli deactivate 1` on the laptop.
- **Pointer does not move although the log shows `dtls client connected`**: run
  `scripts/test-frame.sh --interactive`. Check that the uinput device exists
  (`grep -A4 "lan-mouse virtual input" /proc/bus/input/devices` on the Frame).
- **Laptop connects but is rejected** (no `dtls client connected` line in the Frame log): 0.11.0 does
  not log the rejected fingerprint. Compute the laptop fingerprint with the openssl command above and
  compare it with `[authorized_fingerprints]` in the Frame's `~/.config/lan-mouse/config.toml`.

## End-to-end results

- Laptop real capture: **works for pointer motion** (2026-12-08 12:50, gamescope session). The user pushed the mouse past the laptop's left edge. Laptop log: `client (1) connected @ 192.0.2.33:4242`. Frame log: `dtls client connected, ip: 192.0.2.40:49673`. Frame pointer on `DISPLAY=:0`, sampled every 2 s: (1234,1063) before, then (1177,560), (0,10), (35,686), (0,686), (1506,1079), (1430,1013). Keyboard and clicks from the laptop were not measured in that run (the 2 s samples cannot catch a key press); keyboard through the emulation path was measured separately (Shift, scroll).
- User report after that run (2026-12-08): pointer and keyboard worked in a Chrome app on the Frame; the Steam UI itself did not react; the release bind brought the pointer back to the laptop.
- Final binary (commit 2e18e45, deployed 13:03:45): the laptop connected again at 13:04:24 (`dtls client connected, ip: 192.0.2.40:41837`), and the Frame pointer on `:0` was at a new position afterwards. The user's release-bind confirmation came after this deploy.
- Games on `DISPLAY=:1`: not measured. The user closed the work with "it work" without saying whether a game was tried.
- Plasma session: not tested (the user stopped the work here).
- After reboot: **the service starts by itself** (2026-12-08). The Frame booted at 13:16:42 into the gamescope session; `lan-mouse.service` started at 13:16:57 and created the uinput device; `scripts/test-frame.sh` passed 8 of 8 afterwards. The laptop connected again after the reboot at 13:18:38 (`dtls client connected` in the Frame journal), and the user then reported "it work".
