# SunriseAlarm

A sunrise alarm clock: an **ESP32-C3** device drives a sunrise LED, and an
**iOS app** (SwiftUI) configures it and plays the alarm sound. The two talk over
Bluetooth LE. Firmware updates are delivered over the air, app-relayed over BLE.

## Layout

| Path | What |
|------|------|
| `SunriseAlarm/` | iOS app (Xcode project — note the leading space in `SunriseAlarm/ .xcodeproj`) |
| `SunriseAlarmFirmware/` | ESP32-C3 firmware (PlatformIO + Arduino) — see its README |
| `.github/workflows/` | CI: builds firmware + publishes OTA release |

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
2. GitHub Actions builds `firmware.bin`, injects the version, and publishes it
   plus a `version.json` manifest to a public GitHub Release.
3. The app reads the device's current version over BLE, fetches `version.json`
   from the latest release, and — if newer — downloads `firmware.bin` and streams
   it to the device over BLE.
4. The device flashes the inactive partition slot and reboots. If the new image
   never confirms healthy (crash loop, or the app never re-confirms within
   5 minutes), the bootloader/watchdog rolls back to the previous slot.

The release repo must stay **public** so the app can fetch `version.json`
unauthenticated. The manifest URL is hard-coded in `FirmwareUpdateManager.swift`.

## Remote work via git worktrees

Each worktree is a clean checkout — build artifacts (`.pio/`, `DerivedData/`,
`*.bin`, `xcuserdata/`) are git-ignored, so worktrees never collide.

```bash
git worktree add ../sunrise-feat-x -b feature/x   # new worktree + branch
cd ../sunrise-feat-x
pio run -e esp32c3 -d SunriseAlarmFirmware          # firmware builds per-worktree
xcodebuild -project "SunriseAlarm/ .xcodeproj" -scheme SunriseAlarm \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
git worktree remove ../sunrise-feat-x               # when done
```

PlatformIO installs its toolchain per-worktree under `.pio/`; the first build in
a fresh worktree downloads it.

## Design notes

- **BLE only, no WiFi.** WiFi was dropped — hotel captive portals make it
  unreliable, and the alarm must work anywhere.
- **Light sleep, not deep sleep.** Deep sleep wiped the RAM clock and the alarm
  lost time after ~8h idle. Light sleep keeps the RTC clock running (~1–2 mA →
  days on the 300 mAh battery).
- **Audio is phone-side.** The device only drives the LED; the alarm tone plays
  through the app (AlarmKit).
