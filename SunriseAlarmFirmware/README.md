# SunriseAlarm Firmware — ESP32-C3 Super Mini

BLE sunrise alarm firmware. Pairs with the SunriseAlarm iOS app. A single Arduino
sketch (`SunriseAlarmFirmware.ino`) built with PlatformIO.

## Hardware

- **ESP32-C3 Super Mini** (4MB flash)
- **LED** on GPIO 3 (PWM) — the sunrise light
- **Tilt switch** on GPIO 5 (`INPUT_PULLUP`, wired to GND) — shake to wake
- **Battery** on GPIO 0 via a 2:1 voltage divider — level reported over BLE

No display and no speaker: the alarm *sound* plays on the phone (AlarmKit); the
device only drives the sunrise LED.

## How it works

- **BLE only.** The phone configures the alarm, syncs the clock, and triggers
  OTA updates over BLE. There is no WiFi.
- **Time.** The phone seeds the ESP32 RTC clock on every connect. The RTC keeps
  counting through light sleep, so the alarm survives long idle periods.
- **Light sleep.** When idle the device light-sleeps (~1–2 mA) in 1-second ticks,
  waking on the tilt switch (shake) or the timer. RAM and the clock are retained.
- **OTA.** New firmware is streamed over BLE into the inactive partition slot and
  self-flashed with rollback protection. See the repo root README.

## Build & flash (PlatformIO)

```bash
pio run -e esp32c3                 # build
pio run -e esp32c3 -t upload       # flash over USB
pio device monitor -b 115200       # serial logs
```

The sketch lives in the project root (Arduino IDE layout); `platformio.ini` sets
`src_dir = .` so PlatformIO finds it.

## Partitions

`partitions.csv` is a dual-slot OTA layout for 4MB flash (`app0`/`app1`,
1.875 MB each). Required for OTA — a single-app layout cannot self-update.

## Firmware version

`FIRMWARE_VERSION` is reported over BLE and compared by the app. Local builds use
the in-code `0.0.0-dev` default; CI injects the real version from the git tag.

## Serial test commands (115200 baud)

`s` start sunrise · `z` snooze · `x` stop · `b` advertise · `t` simulate shake ·
`d` force idle (light-sleep) · `v` print battery %
