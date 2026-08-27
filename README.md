# Flytrap 🪤

A menu-bar lid tamper alarm for MacBooks. Arm it before walking away — if anyone
moves the lid, Flytrap blasts a siren at forced max volume, snaps webcam photos
of whoever did it, and logs the event.

Uses the hinge angle sensor ("las") built into Apple Silicon MacBooks, read over
HID (sensor usage page `0x20`, usage `0x8A`).

## Build & install

```sh
./build.sh --install   # builds and copies to ~/Applications/Flytrap.app
open ~/Applications/Flytrap.app
```

## Usage

The flow: click **Arm**, close the lid, walk away. The alarm arms itself the
moment the hinge reads closed (≤10°). Whoever opens the lid trips it.

- **Arm** — waits for the lid to close ("close lid" shows in the menu bar),
  then arms. Opening past the trigger threshold (default 3°, configurable)
  for two consecutive readings trips the alarm.
- **Arm & Lock Screen** — same, but locks the screen first so the alarm can't
  be disarmed without your password. This is the mode to use in a coffee shop.
- **Entry Delay** (default 10 s, configurable, incl. "None") — when the lid
  opens, Flytrap chirps once per second with an orange countdown in the menu
  bar, giving *you* time to log in and hit Disarm before the siren fires.
  Webcam snapshots start immediately, siren only after the delay expires.
- **Test Alarm** — 2 s of siren at half volume plus one webcam snapshot; also
  triggers the camera permission prompt so it never blocks a real alarm.
- **Stop Alarm & Disarm** — silences the siren and restores your previous volume.

When the siren fires:

- A synthesized attack-alarm (2–3.4 kHz whoop alternating with a hi-lo klaxon)
  plays; system volume is forced to max and unmuted every 2 s so the mute key
  can't silence it.
- 8 webcam photos total → `~/Library/Application Support/Flytrap/Snapshots/`
- Everything is logged → `~/Library/Application Support/Flytrap/events.log`

Sleep is handled naturally: the Mac sleeps once the lid closes while armed;
opening the lid wakes it, Flytrap immediately detects the opening, and the
power assertion it holds keeps the Mac from dozing back off mid-alarm.

## Notes

- First **Test Alarm** or **Arm** prompts for camera access — grant it, or
  alarms will still sound but skip snapshots.
- Debug: `Flytrap.app/Contents/MacOS/Flytrap --angle` prints the current
  hinge angle and exits.
- Ad-hoc signed, menu-bar only (`LSUIElement`), no Dock icon.
