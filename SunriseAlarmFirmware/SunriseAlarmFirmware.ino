/*
 * Mini Sunrise Alarm - ESP32-C3 Super Mini with BLE
 *
 * Hardware:
 * - ESP32-C3 Super Mini
 * - LED for sunrise effect (PWM on GPIO 3)
 * - Tilt switch sensor (GPIO 4, INPUT_PULLUP, wired to GND)
 * - Battery voltage divider (2:1) on GPIO 0
 *
 * Features:
 * - BLE connectivity to iOS app
 * - Sunrise LED effect with configurable duration
 * - Deep sleep for battery preservation (alarm mode)
 * - Light sleep for nightlight mode (PWM stays on)
 * - Shake to wake (tilt switch triggers BLE advertising)
 * - AlarmKit integration (alarm sounds on phone)
 *
 * Pin Configuration (ESP32-C3 Super Mini):
 * - GPIO 0: Battery ADC (voltage divider)
 * - GPIO 3: LED (PWM)
 * - GPIO 4: Tilt switch (INPUT_PULLUP, wire to GND)
 */

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <esp_sleep.h>

// ============== PIN DEFINITIONS (ESP32-C3 Super Mini) ==============
#define LED_PIN 3           // GPIO3 - LED for sunrise effect (PWM)
#define TILT_SWITCH_PIN 4   // GPIO4 - Tilt switch (INPUT_PULLUP, wire to GND)
#define BATTERY_ADC_PIN 0   // GPIO0 - Battery voltage (via 2:1 divider)

// Battery configuration
#define VOLTAGE_DIVIDER_RATIO 2.0  // 2:1 voltage divider
#define BATTERY_MIN_VOLTAGE 3.0    // LiPo empty
#define BATTERY_MAX_VOLTAGE 4.2    // LiPo full

// ============== BLE UUIDs (must match iOS app) ==============
#define SERVICE_UUID                      "12345678-1234-5678-1234-56789ABCDEF0"
#define NIGHTLIGHT_BRIGHTNESS_CHAR_UUID   "12345678-1234-5678-1234-56789ABCDEF1"
#define ALARM_MAX_BRIGHTNESS_CHAR_UUID    "12345678-1234-5678-1234-56789ABCDEFA"
#define ALARM_TIME_CHAR_UUID              "12345678-1234-5678-1234-56789ABCDEF2"
#define SUNRISE_DURATION_CHAR_UUID        "12345678-1234-5678-1234-56789ABCDEF3"
#define MODE_CHAR_UUID                    "12345678-1234-5678-1234-56789ABCDEF4"
#define COMMAND_CHAR_UUID                 "12345678-1234-5678-1234-56789ABCDEF5"
#define BATTERY_CHAR_UUID                 "12345678-1234-5678-1234-56789ABCDEF6"
#define TIME_CHAR_UUID                    "12345678-1234-5678-1234-56789ABCDEF7"
#define ALARM_TONE_CHAR_UUID              "12345678-1234-5678-1234-56789ABCDEF8"
#define ALARM_STATUS_CHAR_UUID            "12345678-1234-5678-1234-56789ABCDEF9"

// ============== BLE VARIABLES ==============
BLEServer* pServer = nullptr;
BLECharacteristic* pNightlightBrightnessChar = nullptr;
BLECharacteristic* pAlarmMaxBrightnessChar = nullptr;
BLECharacteristic* pAlarmTimeChar = nullptr;
BLECharacteristic* pSunriseDurationChar = nullptr;
BLECharacteristic* pModeChar = nullptr;
BLECharacteristic* pCommandChar = nullptr;
BLECharacteristic* pBatteryChar = nullptr;
BLECharacteristic* pTimeChar = nullptr;
BLECharacteristic* pAlarmToneChar = nullptr;
BLECharacteristic* pAlarmStatusChar = nullptr;

bool deviceConnected = false;
bool oldDeviceConnected = false;
bool bleAdvertising = false;
unsigned long bleAdvertiseStartTime = 0;

// BLE advertising timeouts
const unsigned long BLE_ADVERTISE_TIMEOUT_SHAKE = 60000;   // 1 minute when shaken awake
const unsigned long BLE_ADVERTISE_TIMEOUT_ALARM = 120000;  // 2 minutes when alarm triggers (will re-advertise if snoozing)

// Track wake source for advertising timeout
enum WakeSource { WAKE_SHAKE, WAKE_ALARM, WAKE_MANUAL };
WakeSource currentWakeSource = WAKE_MANUAL;

// ============== TILT/SHAKE DETECTION ==============
volatile int shakeCount = 0;
volatile unsigned long lastShakeTime = 0;
const unsigned long SHAKE_DEBOUNCE = 50;      // 50ms between individual triggers
const unsigned long SHAKE_WINDOW = 2000;       // 2 second window to count shakes
const int SHAKES_REQUIRED = 7;                 // Need 7 shakes to trigger
bool shakeDetected = false;

// ============== RTC MEMORY (persists across deep sleep) ==============
RTC_DATA_ATTR uint8_t rtc_nightlightBrightness = 77;   // 0-255 (~30% default)
RTC_DATA_ATTR uint8_t rtc_alarmMaxBrightness = 255;    // 0-255 (100% default)
RTC_DATA_ATTR uint8_t rtc_alarmHour = 6;
RTC_DATA_ATTR uint8_t rtc_alarmMinute = 45;
RTC_DATA_ATTR uint8_t rtc_sunriseDuration = 15;        // minutes
RTC_DATA_ATTR uint8_t rtc_mode = 1;                    // 0=nightlight, 1=alarm
RTC_DATA_ATTR uint8_t rtc_alarmTone = 0;               // 0-2 (tone selection for phone)
RTC_DATA_ATTR bool rtc_alarmEnabled = true;
RTC_DATA_ATTR bool rtc_wakeForAlarm = false;           // True if waking for scheduled alarm

// ============== ALARM STATE (runtime) ==============
struct AlarmState {
  uint8_t nightlightBrightness = 77;
  uint8_t alarmMaxBrightness = 255;
  uint8_t alarmHour = 6;
  uint8_t alarmMinute = 45;
  uint8_t sunriseDuration = 15;
  uint8_t mode = 1;
  uint8_t alarmTone = 0;
  bool alarmEnabled = true;
} alarmState;

// ============== TIME ==============
struct TimeStruct {
  int hours = 12;
  int minutes = 0;
  int seconds = 0;
} currentTime;

unsigned long lastSecond = 0;

// ============== SUNRISE EFFECT ==============
bool sunriseActive = false;
unsigned long sunriseStartTime = 0;
unsigned long fullBrightnessReachedTime = 0;
uint8_t activeSunriseDuration = 15;  // Duration locked when sunrise starts (in minutes)
const unsigned long FULL_BRIGHTNESS_TIMEOUT = 600000;  // 10 minutes at full brightness before sleep

// ============== SNOOZE ==============
bool isSnoozing = false;
bool alarmSounding = false;
const unsigned long SNOOZE_DURATION_MS = 10 * 60 * 1000;  // 10 minutes in ms
const uint8_t SNOOZE_SUNRISE_DURATION = 10;  // 10 minute sunrise during snooze

// ============== ALARM CONFIRMATION ==============
// This flag prevents auto-starting sunrise until the user confirms via the app
// Resets on each boot/connection - user must press "Confirm Alarm" each time
bool alarmConfirmedThisSession = false;

// ============== FORWARD DECLARATIONS ==============
void startSunrise();
void startSunriseWithOffset(unsigned long elapsedMs);
void startSnooze();
void startSnoozeWithOffset(unsigned long elapsedMs);
void stopAlarm();
void updateBatteryLevel();
void notifyAlarmStatus();
void startBLEAdvertising(WakeSource source);
void stopBLEAdvertising();
void enterDeepSleep();
void enterDeepSleepUntilAlarm();
uint8_t readBatteryLevel();
void checkAndStartPartialSunrise();

// ============== BLE CALLBACKS ==============
class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* pServer) {
    deviceConnected = true;
    bleAdvertising = false;
    Serial.println("BLE: Client connected");
  }

  void onDisconnect(BLEServer* pServer) {
    deviceConnected = false;
    Serial.println("BLE: Client disconnected");

    // If alarm/snooze is active, restart advertising to allow reconnection
    if (sunriseActive || alarmSounding || isSnoozing) {
      Serial.println("Alarm/snooze active - restarting BLE advertising");
      delay(500);  // Brief delay before restarting
      startBLEAdvertising(WAKE_ALARM);
    } else {
      // In nightlight mode, stay awake with LED on
      // In alarm mode, go to sleep until alarm time
      if (alarmState.mode == 1 && alarmState.alarmEnabled) {
        Serial.println("Alarm mode: going to sleep until alarm");
        enterDeepSleepUntilAlarm();
      }
    }
  }
};

class NightlightBrightnessCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      alarmState.nightlightBrightness = data[0];
      rtc_nightlightBrightness = data[0];  // Save to RTC memory
      if (alarmState.mode == 0 && !sunriseActive) {
        analogWrite(LED_PIN, 255 - alarmState.nightlightBrightness);
      }
      Serial.printf("BLE: Nightlight brightness set to %d\n", alarmState.nightlightBrightness);
    }
  }
};

class AlarmMaxBrightnessCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      alarmState.alarmMaxBrightness = data[0];
      rtc_alarmMaxBrightness = data[0];
      Serial.printf("BLE: Alarm max brightness set to %d\n", alarmState.alarmMaxBrightness);
    }
  }
};

class AlarmTimeCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 2) {
      alarmState.alarmHour = data[0];
      alarmState.alarmMinute = data[1];
      rtc_alarmHour = data[0];
      rtc_alarmMinute = data[1];
      Serial.printf("BLE: Alarm time set to %02d:%02d\n", alarmState.alarmHour, alarmState.alarmMinute);
    }
  }
};

class SunriseDurationCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      alarmState.sunriseDuration = data[0];
      rtc_sunriseDuration = data[0];
      Serial.printf("BLE: Sunrise duration set to %d minutes\n", alarmState.sunriseDuration);
    }
  }
};

class ModeCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      alarmState.mode = data[0];
      rtc_mode = data[0];
      if (!sunriseActive) {
        if (alarmState.mode == 0) {
          analogWrite(LED_PIN, 255 - alarmState.nightlightBrightness);
        } else {
          analogWrite(LED_PIN, 255);  // MOSFET off (active-low)
        }
      }
      Serial.printf("BLE: Mode set to %s\n", alarmState.mode == 0 ? "nightlight" : "alarm");
    }
  }
};

class CommandCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      uint8_t cmd = data[0];
      switch (cmd) {
        case 0x01: // Start sunrise
          startSunrise();
          break;
        case 0x02: // Stop alarm
          stopAlarm();
          break;
        case 0x03: // Sync time (handled by TimeCallback)
          break;
        case 0x04: // Request battery
          updateBatteryLevel();
          break;
        case 0x07: // Snooze from phone
          startSnooze();
          break;
        case 0x08: // Cancel snooze
          stopAlarm();
          break;
        case 0x09: // Confirm/arm alarm - enables alarm and checks if sunrise should start
          alarmState.alarmEnabled = true;
          rtc_alarmEnabled = true;
          alarmConfirmedThisSession = true;  // Allow sunrise to start
          Serial.println("BLE: Alarm confirmed/armed");
          // Check if we should already be in sunrise
          checkAndStartPartialSunrise();
          break;
        case 0x0A: // Snooze with offset - start snooze sunrise at specific elapsed time
          if (pChar->getLength() >= 5) {
            // Read 4 bytes as elapsed milliseconds (little endian)
            uint32_t elapsedMs = data[1] | (data[2] << 8) | (data[3] << 16) | (data[4] << 24);
            Serial.printf("BLE: Snooze with offset received: %lu ms\n", elapsedMs);
            startSnoozeWithOffset(elapsedMs);
          }
          break;
      }
      Serial.printf("BLE: Command received: 0x%02X\n", cmd);
    }
  }
};

class TimeCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 3) {
      currentTime.hours = data[0];
      currentTime.minutes = data[1];
      currentTime.seconds = data[2];
      Serial.printf("BLE: Time synced to %02d:%02d:%02d\n",
                    currentTime.hours, currentTime.minutes, currentTime.seconds);
      // Note: Sunrise is not auto-started here - alarm must be confirmed via app
    }
  }
};

class AlarmToneCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    if (pChar->getLength() >= 1) {
      alarmState.alarmTone = data[0];
      rtc_alarmTone = data[0];
      Serial.printf("BLE: Alarm tone set to %d\n", alarmState.alarmTone);
    }
  }
};

// ============== SHAKE DETECTION ISR ==============
void IRAM_ATTR shakeISR() {
  unsigned long now = millis();

  if (now - lastShakeTime < SHAKE_DEBOUNCE) {
    return;
  }

  if (now - lastShakeTime > SHAKE_WINDOW) {
    shakeCount = 0;
  }

  lastShakeTime = now;
  shakeCount++;

  if (shakeCount >= SHAKES_REQUIRED) {
    shakeDetected = true;
    shakeCount = 0;
  }
}

// ============== SETUP ==============
void setup() {
  Serial.begin(115200);

  // Wait for USB CDC serial to be ready (ESP32-C3 uses USB for serial)
  // Timeout after 3 seconds to not block if no USB connected
  unsigned long serialStart = millis();
  while (!Serial && (millis() - serialStart < 3000)) {
    delay(10);
  }
  delay(100);  // Extra stabilization delay

  Serial.println("\n=== Mini Sunrise Alarm (ESP32-C3) ===");

  // Check wake reason
  esp_sleep_wakeup_cause_t wakeReason = esp_sleep_get_wakeup_cause();
  Serial.printf("Wake reason: %d\n", wakeReason);

  // Restore state from RTC memory
  alarmState.nightlightBrightness = rtc_nightlightBrightness;
  alarmState.alarmMaxBrightness = rtc_alarmMaxBrightness;
  alarmState.alarmHour = rtc_alarmHour;
  alarmState.alarmMinute = rtc_alarmMinute;
  alarmState.sunriseDuration = rtc_sunriseDuration;
  alarmState.mode = rtc_mode;
  alarmState.alarmTone = rtc_alarmTone;
  alarmState.alarmEnabled = rtc_alarmEnabled;

  // Initialize tilt switch with internal pull-up
  pinMode(TILT_SWITCH_PIN, INPUT_PULLUP);
  attachInterrupt(digitalPinToInterrupt(TILT_SWITCH_PIN), shakeISR, CHANGE);
  Serial.println("Shake sensor initialized on GPIO 4");

  // Initialize LED
  pinMode(LED_PIN, OUTPUT);

  // Initialize battery ADC
  pinMode(BATTERY_ADC_PIN, INPUT);

  // Check if waking for alarm (timer wake)
  if (wakeReason == ESP_SLEEP_WAKEUP_TIMER && rtc_wakeForAlarm) {
    Serial.println("Woke for scheduled alarm - starting sunrise");
    rtc_wakeForAlarm = false;
    alarmConfirmedThisSession = true;  // Alarm was confirmed before sleep
    analogWrite(LED_PIN, 255);  // MOSFET off initially (active-low)
    initBLE();
    startSunrise();
  }
  // Check if waking from shake (GPIO wake)
  else if (wakeReason == ESP_SLEEP_WAKEUP_GPIO) {
    Serial.println("Woke from shake - starting BLE advertising");
    rtc_wakeForAlarm = false;
    if (alarmState.mode == 0) {
      analogWrite(LED_PIN, 255 - alarmState.nightlightBrightness);
    } else {
      analogWrite(LED_PIN, 255);  // MOSFET off (active-low)
    }
    initBLE();
    startBLEAdvertising(WAKE_SHAKE);
  }
  else {
    // Normal startup (first boot or manual reset)
    if (alarmState.mode == 0) {
      analogWrite(LED_PIN, 255 - alarmState.nightlightBrightness);
    } else {
      analogWrite(LED_PIN, 255);  // MOSFET off (active-low)
    }
    initBLE();
  }

  lastSecond = millis();
  Serial.println("Setup complete - shake device to start BLE advertising");
}

// ============== MAIN LOOP ==============
void loop() {
  unsigned long currentMillis = millis();

  // Handle shake detection trigger
  // Shake starts BLE advertising when not in alarm/snooze mode
  // (Syncing happens automatically whenever device is connected)
  if (shakeDetected) {
    shakeDetected = false;
    Serial.println("Shake detected!");

    if (!bleAdvertising && !deviceConnected && !sunriseActive && !alarmSounding && !isSnoozing) {
      // Start BLE advertising when not already advertising/connected and not in alarm/snooze
      startBLEAdvertising(WAKE_SHAKE);
    }
  }

  // Check BLE advertising timeout
  // During alarm/snooze loop, keep re-advertising to allow app connection
  if (bleAdvertising && !deviceConnected) {
    unsigned long timeout = (currentWakeSource == WAKE_ALARM) ?
        BLE_ADVERTISE_TIMEOUT_ALARM : BLE_ADVERTISE_TIMEOUT_SHAKE;

    // Use fresh millis() to avoid underflow when advertising just started this loop iteration
    unsigned long now = millis();
    if (now > bleAdvertiseStartTime && (now - bleAdvertiseStartTime) > timeout) {
      // If alarm is sounding or snoozing, restart advertising to stay discoverable
      if (alarmSounding || isSnoozing || sunriseActive) {
        Serial.println("BLE advertising timeout - restarting for alarm loop");
        bleAdvertiseStartTime = millis();  // Reset timer, keep advertising
      } else {
        stopBLEAdvertising();
        Serial.println("BLE advertising timeout");

        // Go to sleep if in alarm mode
        if (alarmState.mode == 1 && alarmState.alarmEnabled) {
          enterDeepSleepUntilAlarm();
        }
      }
    }
  }

  // Handle BLE reconnection
  if (!deviceConnected && oldDeviceConnected) {
    delay(500);
    oldDeviceConnected = deviceConnected;
  }
  if (deviceConnected && !oldDeviceConnected) {
    oldDeviceConnected = deviceConnected;
  }

  // Update time
  if (currentMillis - lastSecond >= 1000) {
    lastSecond = currentMillis;
    updateTime();
    checkAlarm();
  }

  // Handle sunrise effect
  if (sunriseActive) {
    updateSunriseEffect();
  }

  // Serial commands for testing
  if (Serial.available()) {
    char cmd = Serial.read();
    switch (cmd) {
      case 's': startSunrise(); break;
      case 'z': startSnooze(); break;
      case 'x': stopAlarm(); break;
      case 'b': startBLEAdvertising(WAKE_MANUAL); break;
      case 't': shakeDetected = true; break;
      case 'd': enterDeepSleep(); break;
      case 'v': Serial.printf("Battery: %d%%\n", readBatteryLevel()); break;
    }
  }
}

// ============== BLE FUNCTIONS ==============
void initBLE() {
  BLEDevice::init("SunriseAlarm");
  pServer = BLEDevice::createServer();
  pServer->setCallbacks(new ServerCallbacks());

  BLEService* pService = pServer->createService(BLEUUID(SERVICE_UUID), 30);

  // Nightlight brightness characteristic
  pNightlightBrightnessChar = pService->createCharacteristic(
    NIGHTLIGHT_BRIGHTNESS_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR
  );
  pNightlightBrightnessChar->setCallbacks(new NightlightBrightnessCallback());
  pNightlightBrightnessChar->setValue(&alarmState.nightlightBrightness, 1);

  // Alarm max brightness characteristic
  pAlarmMaxBrightnessChar = pService->createCharacteristic(
    ALARM_MAX_BRIGHTNESS_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE
  );
  pAlarmMaxBrightnessChar->setCallbacks(new AlarmMaxBrightnessCallback());
  pAlarmMaxBrightnessChar->setValue(&alarmState.alarmMaxBrightness, 1);

  // Alarm time characteristic
  pAlarmTimeChar = pService->createCharacteristic(
    ALARM_TIME_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE
  );
  pAlarmTimeChar->setCallbacks(new AlarmTimeCallback());
  uint8_t alarmTime[2] = {alarmState.alarmHour, alarmState.alarmMinute};
  pAlarmTimeChar->setValue(alarmTime, 2);

  // Sunrise duration characteristic
  pSunriseDurationChar = pService->createCharacteristic(
    SUNRISE_DURATION_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE
  );
  pSunriseDurationChar->setCallbacks(new SunriseDurationCallback());
  pSunriseDurationChar->setValue(&alarmState.sunriseDuration, 1);

  // Mode characteristic
  pModeChar = pService->createCharacteristic(
    MODE_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE
  );
  pModeChar->setCallbacks(new ModeCallback());
  pModeChar->setValue(&alarmState.mode, 1);

  // Command characteristic
  pCommandChar = pService->createCharacteristic(
    COMMAND_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE
  );
  pCommandChar->setCallbacks(new CommandCallback());

  // Battery characteristic (with notify)
  pBatteryChar = pService->createCharacteristic(
    BATTERY_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY
  );
  pBatteryChar->addDescriptor(new BLE2902());
  uint8_t battery = readBatteryLevel();
  pBatteryChar->setValue(&battery, 1);

  // Time characteristic
  pTimeChar = pService->createCharacteristic(
    TIME_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE
  );
  pTimeChar->setCallbacks(new TimeCallback());

  // Alarm tone characteristic
  pAlarmToneChar = pService->createCharacteristic(
    ALARM_TONE_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE
  );
  pAlarmToneChar->setCallbacks(new AlarmToneCallback());
  pAlarmToneChar->setValue(&alarmState.alarmTone, 1);

  // Alarm status characteristic (with notify)
  pAlarmStatusChar = pService->createCharacteristic(
    ALARM_STATUS_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY
  );
  pAlarmStatusChar->addDescriptor(new BLE2902());
  uint8_t status = 0;
  pAlarmStatusChar->setValue(&status, 1);

  pService->start();
  Serial.println("BLE service started");
}

void notifyAlarmStatus() {
  if (!deviceConnected || !pAlarmStatusChar) return;

  uint8_t status = 0;
  if (isSnoozing) {
    status = 3;  // Snoozing
  } else if (alarmSounding) {
    status = 2;  // Alarm sounding
  } else if (sunriseActive) {
    status = 1;  // Sunrise in progress
  }

  pAlarmStatusChar->setValue(&status, 1);
  pAlarmStatusChar->notify();
  Serial.printf("Alarm status notified: %d\n", status);
}

void startBLEAdvertising(WakeSource source) {
  currentWakeSource = source;
  BLEAdvertising* pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->addServiceUUID(SERVICE_UUID);
  pAdvertising->setScanResponse(true);
  pAdvertising->setMinPreferred(0x06);
  pAdvertising->setMinPreferred(0x12);
  BLEDevice::startAdvertising();
  bleAdvertising = true;
  bleAdvertiseStartTime = millis();

  unsigned long timeout = (source == WAKE_ALARM) ?
      BLE_ADVERTISE_TIMEOUT_ALARM : BLE_ADVERTISE_TIMEOUT_SHAKE;
  Serial.printf("BLE advertising started (%lu sec timeout)\n", timeout / 1000);
}

void stopBLEAdvertising() {
  BLEDevice::stopAdvertising();
  bleAdvertising = false;
  Serial.println("BLE advertising stopped");
}

void updateBatteryLevel() {
  uint8_t battery = readBatteryLevel();
  pBatteryChar->setValue(&battery, 1);
  pBatteryChar->notify();
  Serial.printf("Battery level: %d%%\n", battery);
}

uint8_t readBatteryLevel() {
  int adcValue = analogRead(BATTERY_ADC_PIN);
  float voltage = (adcValue / 4095.0) * 3.3 * VOLTAGE_DIVIDER_RATIO;
  float percentage = (voltage - BATTERY_MIN_VOLTAGE) / (BATTERY_MAX_VOLTAGE - BATTERY_MIN_VOLTAGE) * 100;
  return constrain((uint8_t)percentage, 0, 100);
}

// ============== TIME FUNCTIONS ==============
void updateTime() {
  currentTime.seconds++;
  if (currentTime.seconds >= 60) {
    currentTime.seconds = 0;
    currentTime.minutes++;
    if (currentTime.minutes >= 60) {
      currentTime.minutes = 0;
      currentTime.hours++;
      if (currentTime.hours >= 24) {
        currentTime.hours = 0;
      }
    }
  }
}

void checkAlarm() {
  // Only auto-start sunrise if alarm was confirmed this session
  // This prevents sunrise from starting just because settings were synced
  if (alarmState.mode == 1 && alarmState.alarmEnabled && alarmConfirmedThisSession && !sunriseActive) {
    int alarmMinutes = alarmState.alarmHour * 60 + alarmState.alarmMinute;
    int currentMinutes = currentTime.hours * 60 + currentTime.minutes;
    int sunriseStartMinutes = alarmMinutes - alarmState.sunriseDuration;

    if (sunriseStartMinutes < 0) sunriseStartMinutes += 24 * 60;

    // Calculate how far into sunrise window we are
    int minutesSinceSunriseStart = currentMinutes - sunriseStartMinutes;
    if (minutesSinceSunriseStart < 0) minutesSinceSunriseStart += 24 * 60;

    // If we're at the exact start time, or we're within the first minute of the window
    // (handles case where we might have missed the exact second)
    if (minutesSinceSunriseStart == 0 && currentTime.seconds == 0) {
      startSunrise();
    } else if (minutesSinceSunriseStart > 0 && minutesSinceSunriseStart < alarmState.sunriseDuration) {
      // We're in the sunrise window but haven't started yet - start with offset
      unsigned long elapsedMs = (unsigned long)minutesSinceSunriseStart * 60 * 1000;
      startSunriseWithOffset(elapsedMs);
    }
  }
}

// ============== SLEEP FUNCTIONS ==============
void enterDeepSleep() {
  Serial.println("Entering deep sleep...");
  analogWrite(LED_PIN, 255);  // MOSFET off (active-low)
  delay(100);

  // Configure wake on tilt switch (GPIO 4) - ESP32-C3 uses gpio wakeup
  esp_deep_sleep_enable_gpio_wakeup(1ULL << TILT_SWITCH_PIN, ESP_GPIO_WAKEUP_GPIO_LOW);

  esp_deep_sleep_start();
}

void enterDeepSleepUntilAlarm() {
  // Calculate time until sunrise should start
  int alarmMinutes = alarmState.alarmHour * 60 + alarmState.alarmMinute;
  int currentMinutes = currentTime.hours * 60 + currentTime.minutes;
  int sunriseStartMinutes = alarmMinutes - alarmState.sunriseDuration;

  if (sunriseStartMinutes < 0) sunriseStartMinutes += 24 * 60;

  // Check if we're currently within the sunrise window (between sunrise start and alarm time)
  int minutesSinceSunriseStart = currentMinutes - sunriseStartMinutes;
  if (minutesSinceSunriseStart < 0) minutesSinceSunriseStart += 24 * 60;

  // If we're within the sunrise duration window, start a partial sunrise
  // Only if alarm was confirmed this session
  if (alarmConfirmedThisSession && minutesSinceSunriseStart < alarmState.sunriseDuration && minutesSinceSunriseStart >= 0) {
    unsigned long elapsedMs = (unsigned long)minutesSinceSunriseStart * 60 * 1000;
    Serial.printf("Already in sunrise window (%d min elapsed), starting partial sunrise\n", minutesSinceSunriseStart);
    startSunriseWithOffset(elapsedMs);
    return;
  }

  int minutesUntilSunrise = sunriseStartMinutes - currentMinutes;
  if (minutesUntilSunrise <= 0) {
    minutesUntilSunrise += 24 * 60;  // Next day
  }

  // Don't sleep if alarm is very soon (within 1 minute) and confirmed
  if (alarmConfirmedThisSession && minutesUntilSunrise <= 1) {
    Serial.println("Alarm starting soon, not sleeping");
    startSunrise();
    return;
  }

  uint64_t sleepTimeUs = (uint64_t)minutesUntilSunrise * 60 * 1000000;
  Serial.printf("Sleeping for %d minutes until sunrise...\n", minutesUntilSunrise);

  analogWrite(LED_PIN, 255);  // MOSFET off (active-low)
  delay(100);

  // Mark that we're waking for alarm
  rtc_wakeForAlarm = true;

  // Configure timer wake
  esp_sleep_enable_timer_wakeup(sleepTimeUs);

  // Also allow wake on tilt switch - ESP32-C3 uses gpio wakeup
  esp_deep_sleep_enable_gpio_wakeup(1ULL << TILT_SWITCH_PIN, ESP_GPIO_WAKEUP_GPIO_LOW);

  esp_deep_sleep_start();
}

// ============== SUNRISE FUNCTIONS ==============
void startSunrise() {
  startSunriseWithOffset(0);
}

void startSunriseWithOffset(unsigned long elapsedMs) {
  sunriseActive = true;
  alarmSounding = false;
  isSnoozing = false;
  fullBrightnessReachedTime = 0;

  // Lock the duration at the start of sunrise so changes during sunrise don't affect it
  activeSunriseDuration = alarmState.sunriseDuration;

  // Set the start time in the past to account for elapsed time
  sunriseStartTime = millis() - elapsedMs;

  // Immediately update the LED to the correct brightness for the elapsed time
  unsigned long duration = (unsigned long)activeSunriseDuration * 60 * 1000;
  int brightness = 0;

  if (elapsedMs >= duration) {
    // Already past sunrise duration - go straight to full brightness
    brightness = alarmState.alarmMaxBrightness;
    fullBrightnessReachedTime = millis();
    alarmSounding = true;
    Serial.println("Sunrise already complete - alarm sounding");
    // Start BLE advertising when alarm is sounding (full brightness)
    if (!deviceConnected && !bleAdvertising) {
      startBLEAdvertising(WAKE_ALARM);
    }
  } else {
    // Calculate current brightness based on elapsed time
    float progress = (float)elapsedMs / duration;
    float easedProgress = progress * progress;
    brightness = (int)(easedProgress * alarmState.alarmMaxBrightness);

    // Ensure minimum visible brightness when sunrise starts (at least 5%)
    if (brightness < 13 && elapsedMs > 0) {
      brightness = 13;  // ~5% of 255
    }
  }

  // Actually turn on the LED (inverted for active-low MOSFET)
  analogWrite(LED_PIN, 255 - brightness);
  Serial.printf("LED ON: brightness=%d (elapsed=%lu ms, duration=%d min, maxBright=%d)\n",
                brightness, elapsedMs, activeSunriseDuration, alarmState.alarmMaxBrightness);

  notifyAlarmStatus();
}

// Check if we should be in the middle of a sunrise and start if so
// Called when alarm is confirmed via app
void checkAndStartPartialSunrise() {
  if (alarmState.mode != 1 || !alarmState.alarmEnabled || !alarmConfirmedThisSession || sunriseActive) return;

  int alarmMinutes = alarmState.alarmHour * 60 + alarmState.alarmMinute;
  int currentMinutes = currentTime.hours * 60 + currentTime.minutes;
  int sunriseStartMinutes = alarmMinutes - alarmState.sunriseDuration;

  if (sunriseStartMinutes < 0) sunriseStartMinutes += 24 * 60;

  // Calculate minutes since sunrise should have started
  int minutesSinceSunriseStart = currentMinutes - sunriseStartMinutes;
  if (minutesSinceSunriseStart < 0) minutesSinceSunriseStart += 24 * 60;

  // If we're within the sunrise window, start partial sunrise
  if (minutesSinceSunriseStart >= 0 && minutesSinceSunriseStart < alarmState.sunriseDuration) {
    unsigned long elapsedMs = (unsigned long)minutesSinceSunriseStart * 60 * 1000;
    Serial.printf("checkAndStartPartialSunrise: %d min into sunrise, starting\n", minutesSinceSunriseStart);
    startSunriseWithOffset(elapsedMs);
  }
}

void startSnooze() {
  startSnoozeWithOffset(0);
}

void startSnoozeWithOffset(unsigned long elapsedMs) {
  Serial.printf("startSnoozeWithOffset() called - elapsed: %lu ms\n", elapsedMs);

  sunriseActive = true;
  alarmSounding = false;
  isSnoozing = true;
  fullBrightnessReachedTime = 0;
  alarmConfirmedThisSession = true;  // Keep alarm active during snooze

  // Set start time in the past to account for elapsed time
  sunriseStartTime = millis() - elapsedMs;

  // Calculate current brightness based on elapsed time
  unsigned long snoozeDuration = (unsigned long)SNOOZE_SUNRISE_DURATION * 60 * 1000; // 10 min in ms
  int brightness = 0;

  if (elapsedMs >= snoozeDuration) {
    // Snooze sunrise complete - at full brightness, alarm sounding
    brightness = alarmState.alarmMaxBrightness;
    fullBrightnessReachedTime = millis();
    alarmSounding = true;
    Serial.println("Snooze sunrise complete - alarm sounding");
    if (!deviceConnected && !bleAdvertising) {
      startBLEAdvertising(WAKE_ALARM);
    }
  } else {
    // Calculate current brightness
    float progress = (float)elapsedMs / snoozeDuration;
    float easedProgress = progress * progress;
    brightness = (int)(easedProgress * alarmState.alarmMaxBrightness);

    // Ensure minimum visible brightness
    if (brightness < 13) {
      brightness = 13;  // ~5% minimum
    }

    // Start advertising during snooze sunrise so app can send stop command
    if (!deviceConnected && !bleAdvertising) {
      Serial.println("Starting BLE advertising for snooze period");
      startBLEAdvertising(WAKE_ALARM);
    }
  }

  analogWrite(LED_PIN, 255 - brightness);  // Inverted for active-low MOSFET
  Serial.printf("Snooze LED: brightness=%d (elapsed=%lu ms)\n", brightness, elapsedMs);

  notifyAlarmStatus();
}

void stopAlarm() {
  Serial.println("stopAlarm() called");

  sunriseActive = false;
  alarmSounding = false;
  isSnoozing = false;
  alarmConfirmedThisSession = false;  // Require re-confirmation for next alarm

  // Turn off LED immediately regardless of mode (inverted for active-low MOSFET)
  analogWrite(LED_PIN, 255);
  Serial.println("LED OFF");

  notifyAlarmStatus();

  // Handle based on mode
  if (alarmState.mode == 0) {
    // Nightlight mode: restore nightlight brightness (inverted for active-low MOSFET)
    analogWrite(LED_PIN, 255 - alarmState.nightlightBrightness);
    Serial.printf("Alarm stopped - nightlight mode, brightness=%d\n", alarmState.nightlightBrightness);
  } else {
    // Alarm mode: LED stays off, consider sleep
    Serial.println("Alarm stopped - alarm mode, LED off");
    if (alarmState.alarmEnabled && !deviceConnected) {
      Serial.println("Going to sleep until next alarm...");
      enterDeepSleepUntilAlarm();
    }
  }
}

void updateSunriseEffect() {
  unsigned long elapsed = millis() - sunriseStartTime;

  // Use the locked duration (set when sunrise started) so changes don't affect ongoing sunrise
  uint8_t effectiveDuration = isSnoozing ? SNOOZE_SUNRISE_DURATION : activeSunriseDuration;
  unsigned long duration = (unsigned long)effectiveDuration * 60 * 1000;

  if (elapsed >= duration) {
    // Sunrise complete - at full brightness (inverted for active-low MOSFET)
    analogWrite(LED_PIN, 255 - alarmState.alarmMaxBrightness);

    if (fullBrightnessReachedTime == 0) {
      fullBrightnessReachedTime = millis();
      alarmSounding = true;

      // Clear snoozing flag so status reports correctly as "alarm sounding"
      if (isSnoozing) {
        Serial.println("Snooze sunrise complete - alarm sounding again");
        isSnoozing = false;
      } else {
        Serial.println("Sunrise complete - alarm sounding, waiting for phone");
      }

      // Start BLE advertising for phone to connect
      if (!deviceConnected && !bleAdvertising) {
        startBLEAdvertising(WAKE_ALARM);
      }

      notifyAlarmStatus();
    }

    // After timeout at full brightness, turn off and sleep
    if (millis() - fullBrightnessReachedTime >= FULL_BRIGHTNESS_TIMEOUT) {
      Serial.println("Alarm timeout - no phone response, going to sleep");
      stopAlarm();
    }
  } else {
    // Sunrise in progress - gradually increase brightness (inverted for active-low MOSFET)
    float progress = (float)elapsed / duration;
    float easedProgress = progress * progress;  // Ease-in curve
    int brightness = (int)(easedProgress * alarmState.alarmMaxBrightness);
    analogWrite(LED_PIN, 255 - brightness);
  }
}
