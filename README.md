# Sunrise Alarm

A wake-up light alarm that wakes you with a gradual sunrise instead of a jarring sound. A custom ESP32-driven lamp fades from a deep dawn glow up to full daylight over a set window before your alarm time, paired with an iOS app for scheduling and control.

## How it works

The iOS app sets the alarm and sends the schedule to the device. The firmware drives an LED light that ramps brightness and color temperature along a sunrise curve in the minutes leading up to wake time, with optional ambient audio. A Live Activity surfaces the next alarm on the lock screen.

## Repository layout

- `SunriseAlarm/` — iOS app (Swift), including the `SunriseAlarmLiveActivityWidget` lock-screen widget.
- `SunriseAlarmFirmware/` — ESP32 firmware that drives the light along the sunrise curve.
- `Objects/` — 3D-printable lamp parts (`.obj` / `.3mf` / `.mtl`).
- `Resources/` — wake audio tracks.
- `Images/` — app art and UI assets.

## Hardware

- ESP32 microcontroller
- Addressable / PWM LED light source
- 3D-printed diffuser enclosure

## Status

Working iOS app plus firmware. Hardware enclosure modeled in `Objects/`.
