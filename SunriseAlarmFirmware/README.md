# Mini Sunrise Alarm - ESP32-C6 Prototype

A prototype for a sunrise alarm clock using the Seeed Xiao ESP32-C6 module.

## Hardware Components

- **Seeed Xiao ESP32-C6** - Main microcontroller
- **0.91" OLED Display** (SSD1306, I2C, 128x32) - Time and status display
- **MAX98357A I2S Audio Amplifier** - Audio playback for alarm sounds
- **LED** - Sunrise simulation effect (PWM controlled on GPIO 1)
- **Tilt Switch** - Shake detection for snooze/BLE advertising

## Wiring

### OLED Display (I2C)
- **VCC** → 3.3V
- **GND** → GND
- **SDA** → GPIO 22 (D4)
- **SCL** → GPIO 23 (D5)

### MAX98357A I2S Audio Amplifier
- **VIN** → 3.3V or 5V (check your module)
- **GND** → GND
- **BCLK** → GPIO 16 (D6)
- **LRCLK/WS** → GPIO 17 (D7)
- **DIN** → GPIO 18 (D8)
- **GAIN** → Leave floating (9dB) or tie to GND (12dB) or VIN (15dB)

### LED
- **Anode** → GPIO 1 (D1/A1)
- **Cathode** → GND (through appropriate resistor, typically 220Ω-1kΩ depending on LED)

### Tilt Switch
- One pin → GPIO 0 (D0/A0)
- Other pin → GND

## Setup Instructions

1. **Install Arduino IDE** with ESP32 board support:
   - Add ESP32 board manager URL: `https://raw.githubusercontent.com/espressif/arduino-esp32/gh-pages/package_esp32_index.json`
   - Install "esp32" by Espressif Systems
   - Select board: **XIAO ESP32C6**

2. **Install Required Libraries**:
   - Adafruit GFX Library
   - Adafruit SSD1306
   - Wire (usually included with ESP32)

3. **Prepare Audio Files**:
   - Convert alarm tones to 16-bit mono WAV at 22.05kHz:
     ```bash
     ffmpeg -i tone.mp3 -ar 22050 -ac 1 -acodec pcm_s16le -f wav sound1.wav
     ```
   - Create `data/` folder in project directory
   - Place `sound1.wav` through `sound5.wav` in `data/` folder
   - Upload LittleFS filesystem (Tools → ESP32 Sketch Data Upload)

4. **Upload Code**:
   - Connect ESP32-C6 via USB
   - Select correct port in Arduino IDE
   - Upload the sketch

## Usage

### Current Features (Prototype)

- **Time Display**: Shows current time in 24-hour and 12-hour format
- **Sunrise Effect**: Smooth LED brightness increase over 5 seconds
- **Serial Interface**: Send 's' or 'S' via Serial Monitor to trigger sunrise effect

### Testing

1. Open Serial Monitor at 115200 baud
2. Send 's' to start the sunrise effect
3. Watch the LED gradually brighten over 5 seconds
4. Time will update and display on OLED

### Default Time

The clock starts at **3:46 PM (15:46)** as set in the code. In the full version, this will sync with NTP (Network Time Protocol).

## Future Enhancements

- [ ] WiFi connection for NTP time synchronization
- [ ] Alarm time setting via web interface/mobile app
- [ ] Multiple alarm presets
- [ ] Audio file selection and volume control
- [ ] Gradual audio volume increase during sunrise
- [ ] Snooze functionality

## Important Notes

1. **Pin Mapping**: Verify GPIO pin numbers match your ESP32-C6 board's actual pinout. The Seeed Xiao ESP32-C6 may have different pin assignments than standard ESP32-C6 modules.

2. **Audio Files**: WAV files must be 16-bit mono at 22.05kHz sample rate. Use ffmpeg to convert from MP3 or other formats.

3. **LED Power**: Ensure your LED and resistor combination is appropriate for the GPIO output current limits (typically 12mA per pin, use external transistor/mosfet for high-power LEDs).

4. **I2C Address**: If your OLED doesn't use 0x3C, change `SCREEN_ADDRESS` in the code to match (common alternatives: 0x3D).

5. **MAX98357A Power**: Use a solid 3.3V or 5V supply with short ground wires to avoid hiss/distortion. Add 100µF capacitor on VIN if needed.

## Troubleshooting

- **OLED not displaying**: Check I2C wiring and address (try 0x3C or 0x3D)
- **LED not working**: Verify GPIO pin number and ensure proper resistor
- **No audio**: Check MAX98357A wiring (BCLK, LRCLK, DIN) and power supply
- **Audio distortion/hiss**: Add decoupling capacitor, shorten ground wires
- **LittleFS mount failed**: Ensure partition scheme includes SPIFFS/LittleFS space
- **Compilation errors**: Ensure all required libraries are installed

## License

Prototype code for personal use.

