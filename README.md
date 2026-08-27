# Flytrap 🪤

**A burglar alarm for your MacBook's lid.**

Leaving your Mac at a coffee shop table while you grab your order? Arm Flytrap,
close the lid, walk away. If anyone opens it, Flytrap:

1. 📸 **starts photographing them** with the webcam, immediately
2. ⏱️ **chirps a 10-second countdown** (so *you* can disarm it when it's just you)
3. 🚨 **fires a genuinely nasty siren at maximum volume** — and re-forces the
   volume every 2 seconds, so the mute key won't save them

It works because MacBooks secretly have a **hinge angle sensor** — your Mac
always knows exactly how far open its lid is, in degrees. Flytrap just listens.

Like its namesake plant: a hinged lid, sitting perfectly still, waiting for
something to touch it.

## What you need

- A MacBook with the lid angle sensor: **any Apple Silicon MacBook**, or a
  16-inch MacBook Pro (2019) or newer. (Desktop Macs have no lid — Flytrap
  will tell you if it can't find the sensor.)
- macOS 13 or newer.
- To build it: the free Xcode Command Line Tools. If you don't have them,
  run `xcode-select --install` — or let an AI agent handle it (below).

## Install

### Option 1: Let an AI agent do it

Using [Claude Code](https://claude.com/claude-code), Codex, Cursor, Gemini
CLI, or any coding agent with terminal access? Paste this:

> Clone https://github.com/pratikaman/Flytrap and install it: run
> `./build.sh --install` (install Xcode Command Line Tools first if `swiftc`
> is missing), then launch `~/Applications/Flytrap.app`. Confirm the shield
> icon appears in my menu bar, then tell me to click "Test Alarm" so I can
> grant camera permission.

That's the whole install. The agent builds it from source on your machine, so
you're never running a mystery binary.

### Option 2: Do it yourself

```sh
git clone https://github.com/pratikaman/Flytrap.git
cd Flytrap
./build.sh --install     # builds and copies to ~/Applications/Flytrap.app
open ~/Applications/Flytrap.app
```

A shield appears in your menu bar with your **live hinge angle** next to it
(yes, your Mac is a protractor now). Click it to open the trap panel — dark,
neon-green, with a tiny animated MacBook that mirrors your real lid as you
move it. **First thing:** click **poke the trap · 2s test** and grant camera
access when macOS asks — that way the permission dialog never gets in the way
of a real alarm.

## Using it

| Button | What it does |
|---|---|
| **Arm the Trap** | Waits for you to close the lid (menu bar shows "close lid"), then arms itself. |
| **Arm & Lock Screen** | Same, but locks your screen first — so nobody can just click "Disarm". **Use this one in public.** |
| **Disarm** / **STOP THE SIREN** | Stands down, silences everything, restores your volume. |
| **poke the trap · 2s test** | A short half-volume preview + one webcam snapshot. |

When an armed lid opens, the menu bar shows an orange countdown and Flytrap
chirps once per second. Log in and hit **DISARM — IT'S ME** before it hits
zero and nothing happens. Otherwise: siren, photos, log entry.

Settings in the panel:

- **Sensitivity** (default 3°) — how far the lid must move to trip.
- **Grace period** (default 10 s) — your window to disarm before the siren.
  Set to **off** if you want instant fury.
- **Launch at login** — so it's always ready.

Your evidence lives in `~/Library/Application Support/Flytrap/`:
`Snapshots/` for the photos, `events.log` for a timestamped record of every
arm, trigger, and disarm (the **evidence** and **log** links at the bottom of
the panel take you there).

## FAQ

**The Mac sleeps when the lid closes — doesn't that kill the alarm?**
No. Flytrap arms *before* sleep, and the thief opening the lid *wakes* the
Mac — Flytrap catches the opening the moment it comes back, and holds a power
assertion so the Mac can't doze back off mid-siren.

**Can't a thief just mute it?**
The siren re-forces max volume and un-mutes every 2 seconds. Their real
options are your password or a sledgehammer.

**No photos were taken.**
Grant camera access: run **Test Alarm** once, or check System Settings →
Privacy & Security → Camera → Flytrap. Alarms still sound without it.

**"Lid angle sensor not found."**
Your Mac doesn't have the sensor (Intel MacBooks before the 16-inch 2019, or
any desktop Mac).

## Uninstall

```sh
osascript -e 'quit app "Flytrap"'
rm -rf ~/Applications/Flytrap.app ~/Library/"Application Support"/Flytrap
```

## How it works (for the curious)

The hinge sensor is a HID device literally named `las` (lid angle sensor) on
the Sensor usage page (`0x20`), usage `0x8A`. Feature report ID 1 returns the
angle as a little-endian 16-bit integer in degrees — `0` closed, ~`125` at a
comfortable typing angle. Flytrap polls it at 10 Hz while armed and requires
two consecutive out-of-range readings before tripping, so a single glitchy
sample can't false-alarm.

The siren is synthesized live with `AVAudioEngine` — a 2–3.4 kHz sweep (the
band human ears are most sensitive to) alternating with a 1400/1000 Hz
klaxon, as tanh-clipped near-square waves. No audio files shipped.

Volume forcing uses Core Audio's virtual main volume property; snapshots use
`AVFoundation`; "Arm & Lock Screen" uses the same lock call as ⌃⌘Q.

Debug: `~/Applications/Flytrap.app/Contents/MacOS/Flytrap --angle` prints the
current hinge angle and exits.

---

Ad-hoc signed, menu-bar only, no Dock icon, no network access, no analytics.
Your lid's business stays your business.
