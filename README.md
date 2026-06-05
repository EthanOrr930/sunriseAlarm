# Sunrise Alarm

A wake-up light alarm that wakes you with a gradual sunrise instead of a jarring sound. A custom ESP32-driven lamp fades from a deep dawn glow up to full daylight over a set window before your alarm time, paired with an iOS app for scheduling and control.

## How it works

The iOS app sets the alarm and sends the schedule to the device over Bluetooth LE. The firmware drives an LED light that ramps brightness along a sunrise curve in the minutes leading up to wake time; the alarm *sound* plays on the phone (AlarmKit). A Live Activity surfaces the next alarm on the lock screen.

## Repository layout

- `SunriseAlarm/` — iOS app (Swift), including the `SunriseAlarmLiveActivityWidget` lock-screen widget. Note the leading space in `SunriseAlarm/ .xcodeproj`.
- `SunriseAlarmFirmware/` — ESP32-C3 firmware that drives the light along the sunrise curve (PlatformIO + Arduino) — see its README.
- `.github/workflows/` — CI that builds the firmware and publishes OTA releases.
- `Objects/` — 3D-printable lamp parts (`.obj` / `.3mf` / `.mtl`).
- `Resources/` — wake audio tracks (played by the app).
- `Images/` — app art and UI assets.

## Hardware

- ESP32-C3 Super Mini microcontroller (4MB flash)
- PWM LED light source (GPIO 3)
- Tilt switch for shake-to-wake (GPIO 5)
- 3D-printed diffuser enclosure (`Objects/`)

## Building

**Firmware:**
```bash
pio run -e esp32c3 -d SunriseAlarmFirmware
```

**iOS app** (mind the leading space in the project path):
```bash
xcodebuild -project "SunriseAlarm/ .xcodeproj" -scheme SunriseAlarm \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

## Over-the-air firmware updates

1. Tag a release: `git tag v1.2.3 && git push origin v1.2.3`.
2. GitHub Actions builds `firmware.bin`, injects the version, and publishes it plus a `version.json` manifest to a public GitHub Release.
3. The app reads the device's current version over BLE, fetches `version.json` from the latest release, and — if newer — downloads `firmware.bin` and streams it to the device over BLE.
4. The device flashes the inactive partition slot and reboots. If the new image never confirms healthy (crash loop, or the app never re-confirms within 5 minutes), the bootloader/watchdog rolls back to the previous slot.

The repo must stay **public** so the app can fetch `version.json` unauthenticated. The manifest URL is hard-coded in `FirmwareUpdateManager.swift`.

Only the repo owner can publish an OTA update (public ≠ writable; only write-access can publish a Release). Full process + access model: [docs/FIRMWARE_UPDATES.md](docs/FIRMWARE_UPDATES.md).

## Remote work via git worktrees

Build artifacts (`.pio/`, `DerivedData/`, `*.bin`, `xcuserdata/`) are git-ignored, so each worktree is a clean, independent checkout.

```bash
git worktree add ../sunrise-feat-x -b feature/x
cd ../sunrise-feat-x
pio run -e esp32c3 -d SunriseAlarmFirmware
git worktree remove ../sunrise-feat-x   # when done
```

## Design notes

- **BLE only, no WiFi** — hotel captive portals make WiFi unreliable, and the alarm must work anywhere.
- **Light sleep, not deep sleep** — deep sleep wiped the RAM clock and the alarm lost time after ~8h idle. Light sleep keeps the RTC clock running (~1–2 mA → days on the 300 mAh battery).
- **Audio is phone-side** — the device only drives the LED; the alarm tone plays through the app (AlarmKit).

## Status

Working iOS app plus firmware, with OTA updates and a 3D-printed enclosure modeled in `Objects/`.
