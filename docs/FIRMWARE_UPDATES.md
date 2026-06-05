# Firmware: remote development & over-the-air updates

How to work on the ESP32-C3 firmware from anywhere and ship it to devices over
the air — and who is allowed to push an update.

## The update pipeline

```
  you push a tag ──► GitHub Actions builds firmware.bin ──► GitHub Release
                                                                │
                                              version.json + firmware.bin (public)
                                                                │
                          iOS app reads device version over BLE, fetches the
                          manifest, and if newer streams firmware.bin to the
                          device over BLE ──► device flashes the spare slot,
                          reboots, and confirms (or rolls back).
```

The device only ever installs firmware that came from a **GitHub Release**. The
app is just the courier — it cannot build firmware, only relay what the Release
publishes.

## Who can push an update (access model)

This is the important part. **Only you can publish firmware that reaches a
device**, because:

- The repo is **public for reading only**. Public ≠ writable — a random person
  on GitHub cannot push commits or publish releases here. Only collaborators with
  write access can, and the only collaborator is the owner (`EthanOrr930`).
- OTA artifacts come exclusively from **Releases**, and publishing a Release
  requires **write access**. So only you can put a `firmware.bin` where the app
  will fetch it.
- `main` is **branch-protected**: no force-pushes, no deletion. Outside pull
  requests can be opened but never merge themselves — you approve and merge.

To keep it that way: don't add collaborators with write access, and don't make
the CI publish from untrusted forks (the workflow only runs on tags you push).

### What is *not* locked down (and why that's fine here)

The BLE link itself is open: the firmware accepts any image streamed to the OTA
characteristics — it verifies the image's integrity (MD5 + the bootloader's own
checks) but not its *authorship*. So someone physically near the device, with the
app's BLE protocol, could in principle flash their own build.

That's an accepted trade-off for a personal device: it requires Bluetooth range
and reverse-engineering the protocol, and the worst case is bricking your own
nightstand lamp (which a USB reflash fixes). If this ever needs hardening, the
path is image **signature verification** (device holds a public key, CI signs
with the private key) and/or ESP32 **Secure Boot v2** — not needed today.

## Working on the firmware remotely

Use a git worktree so each task is an isolated checkout (build artifacts are
git-ignored, so worktrees never collide):

```bash
git worktree add ../sunrise-fw -b feature/my-change
cd ../sunrise-fw
```

Build (and flash, if a device is on USB):

```bash
pio run -e esp32c3 -d SunriseAlarmFirmware          # build
pio run -e esp32c3 -d SunriseAlarmFirmware -t upload # flash over USB
pio device monitor -b 115200                         # serial logs
```

Open a PR into `main` when ready. Merging is yours alone.

## Publishing an over-the-air update

1. Land your firmware change on `main`.
2. Tag and push:
   ```bash
   git tag v1.2.3
   git push origin v1.2.3
   ```
3. GitHub Actions (`.github/workflows/firmware-release.yml`) builds the firmware
   with `FIRMWARE_VERSION=1.2.3` baked in, then publishes `firmware.bin` +
   `version.json` to the `v1.2.3` Release.
4. The next time the app connects to a device, it reads the device's version,
   sees `1.2.3` is newer, and offers the update. The user taps Install; the app
   streams it over BLE.

**The tag is the single source of truth for the version.** The string the device
reports over BLE equals the tag, equals the version in `version.json`. Don't
hand-edit versions out of band or the app's "is this newer?" check breaks.

### First-time bootstrapping

A brand-new device must be flashed once over USB (`-t upload`) with firmware that
already contains the OTA characteristics. After that, every subsequent update can
go over the air.

## Rollback safety

A freshly flashed image boots in a *pending* state and must be confirmed healthy:

- The app reconnects after the reboot, reads the new version, and sends a
  confirm command → the image is marked valid.
- If the new image crash-loops, or the app never confirms within 5 minutes, the
  device reverts to the previous slot. A bad update cannot permanently brick the
  device over the air.
