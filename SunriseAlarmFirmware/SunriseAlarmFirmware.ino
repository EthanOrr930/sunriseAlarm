/*
 * Mini Sunrise Alarm - ESP32-C3 Super Mini with BLE
 *
 * Hardware:
 * - ESP32-C3 Super Mini
 * - LED for sunrise effect (PWM on GPIO 3)
 * - Tilt switch sensor (GPIO 5, INPUT_PULLUP, wired to GND)
 * - Battery voltage divider (2:1) on GPIO 0
 *
 * Features:
 * - BLE connectivity to iOS app
 * - Sunrise LED effect with configurable duration
 * - Light sleep for battery preservation (keeps RTC time across sleep)
 * - Shake to wake (tilt switch triggers BLE advertising)
 * - AlarmKit integration (alarm sounds on phone)
 * - Time tracked via the ESP32 RTC clock (seeded by the phone over BLE), so
 *   the alarm survives long idle periods that wiped the old RAM counter.
 *
 * Pin Configuration (ESP32-C3 Super Mini):
 * - GPIO 0: Battery ADC (voltage divider)
 * - GPIO 3: LED (PWM)
 * - GPIO 5: Tilt switch (INPUT_PULLUP, wire to GND)
 */

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <esp_sleep.h>
#include <driver/gpio.h>
#include <time.h>
#include <sys/time.h>
#include <Update.h>
#include <esp_ota_ops.h>

#ifndef FIRMWARE_VERSION
#define FIRMWARE_VERSION "0.0.0-dev"   // overridden by the build flag / CI
#endif

// ============== PIN DEFINITIONS (ESP32-C3 Super Mini) ==============
#define LED_PIN 3           // GPIO3 - LED for sunrise effect (PWM)
#define TILT_SWITCH_PIN 5   // GPIO5 - Tilt switch (INPUT_PULLUP, wire to GND)
#define BATTERY_ADC_PIN 0   // GPIO0 - Battery voltage (via 2:1 divider)

// Battery configuration
#define VOLTAGE_DIVIDER_RATIO 2.0  // 2:1 voltage divider
#define BATTERY_MIN_VOLTAGE 3.0    // LiPo empty
#define BATTERY_MAX_VOLTAGE 4.2    // LiPo full

// ============== BLE UUIDs (must match iOS app) ==============
#define SERVICE_UUID                      "12345678-1234-5678-1234-56789ABCDEF0"
#define ALARM_MAX_BRIGHTNESS_CHAR_UUID    "12345678-1234-5678-1234-56789ABCDEFA"
#define ALARM_TIME_CHAR_UUID              "12345678-1234-5678-1234-56789ABCDEF2"
#define SUNRISE_DURATION_CHAR_UUID        "12345678-1234-5678-1234-56789ABCDEF3"
#define COMMAND_CHAR_UUID                 "12345678-1234-5678-1234-56789ABCDEF5"
#define BATTERY_CHAR_UUID                 "12345678-1234-5678-1234-56789ABCDEF6"
#define TIME_CHAR_UUID                    "12345678-1234-5678-1234-56789ABCDEF7"
#define ALARM_TONE_CHAR_UUID              "12345678-1234-5678-1234-56789ABCDEF8"
#define ALARM_STATUS_CHAR_UUID            "12345678-1234-5678-1234-56789ABCDEF9"
#define FW_VERSION_CHAR_UUID              "12345678-1234-5678-1234-56789ABCDEFB"  // read: firmware version string
#define OTA_CONTROL_CHAR_UUID             "12345678-1234-5678-1234-56789ABCDEFC"  // write+notify: OTA control/acks
#define OTA_DATA_CHAR_UUID                "12345678-1234-5678-1234-56789ABCDEFD"  // write-no-response: firmware bytes

// ============== BLE VARIABLES ==============
BLEServer* pServer = nullptr;
BLECharacteristic* pAlarmMaxBrightnessChar = nullptr;
BLECharacteristic* pAlarmTimeChar = nullptr;
BLECharacteristic* pSunriseDurationChar = nullptr;
BLECharacteristic* pCommandChar = nullptr;
BLECharacteristic* pBatteryChar = nullptr;
BLECharacteristic* pTimeChar = nullptr;
BLECharacteristic* pAlarmToneChar = nullptr;
BLECharacteristic* pAlarmStatusChar = nullptr;
BLECharacteristic* pFwVersionChar = nullptr;
BLECharacteristic* pOtaControlChar = nullptr;
BLECharacteristic* pOtaDataChar = nullptr;

bool deviceConnected = false;
bool oldDeviceConnected = false;
bool bleAdvertising = false;
bool bleInitialized = false;            // BLE stack is torn down while idle so light sleep can engage
unsigned long bleAdvertiseStartTime = 0;

// ============== LIGHT SLEEP ==============
// While idle the device light-sleeps in short ticks, waking on the tilt switch
// (shake) or the timer. RAM + the RTC clock survive, so time is never lost.
const uint64_t LIGHT_SLEEP_TICK_US = 1000000ULL;   // 1s wake cadence to re-check the alarm
unsigned long lastGpioWakeTime = 0;                // stay awake briefly after a shake to count triggers

// BLE advertising timeouts
const unsigned long BLE_ADVERTISE_TIMEOUT_SHAKE = 60000;   // 1 minute when shaken awake
const unsigned long BLE_ADVERTISE_TIMEOUT_ALARM = 120000;  // 2 minutes when alarm triggers

// Track wake source for advertising timeout
enum WakeSource { WAKE_SHAKE, WAKE_ALARM, WAKE_MANUAL };
WakeSource currentWakeSource = WAKE_MANUAL;

// ============== TILT/SHAKE DETECTION ==============
volatile int shakeCount = 0;
volatile unsigned long lastShakeTime = 0;
const unsigned long SHAKE_DEBOUNCE = 30;       // 30ms between individual triggers
const unsigned long SHAKE_WINDOW = 3000;       // 3 second window to count shakes
const int SHAKES_REQUIRED = 9;                 // Need 9 triggers to detect shake
bool shakeDetected = false;

// ============== RTC MEMORY (persists across deep sleep) ==============
RTC_DATA_ATTR uint8_t rtc_alarmMaxBrightness = 255;    // 0-255 (100% default)
RTC_DATA_ATTR uint8_t rtc_alarmHour = 6;
RTC_DATA_ATTR uint8_t rtc_alarmMinute = 45;
RTC_DATA_ATTR uint8_t rtc_sunriseDuration = 15;        // minutes
RTC_DATA_ATTR uint8_t rtc_alarmTone = 0;               // 0-2 (tone selection for phone)
RTC_DATA_ATTR bool rtc_alarmEnabled = true;
RTC_DATA_ATTR bool rtc_alarmFiredThisCycle = false;    // True after alarm fires, reset when new alarm set

// ============== ALARM STATE (runtime) ==============
struct AlarmState {
  uint8_t alarmMaxBrightness = 255;
  uint8_t alarmHour = 6;
  uint8_t alarmMinute = 45;
  uint8_t sunriseDuration = 15;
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

// ============== OTA (firmware update over BLE) ==============
// The phone downloads firmware.bin from a GitHub Release and streams it here in
// chunks; we flash it into the inactive OTA slot via Update.h and reboot.
bool otaInProgress = false;
uint32_t otaTotalSize = 0;
uint32_t otaBytesReceived = 0;
uint32_t otaLastAckBytes = 0;
const uint32_t OTA_ACK_INTERVAL = 3072;  // notify progress every ~3KB (flow-control credit)

// Post-OTA rollback guard: a freshly flashed image boots in PENDING_VERIFY. If
// the phone doesn't send CONFIRM_HEALTHY within this window we force a rollback.
bool otaPendingValidation = false;
unsigned long otaValidationDeadline = 0;
const unsigned long OTA_VALIDATION_TIMEOUT = 5UL * 60UL * 1000UL;  // 5 minutes

// OTA control opcodes (phone -> device)
#define OTA_OP_BEGIN            0x01
#define OTA_OP_END              0x02
#define OTA_OP_ABORT            0x03
#define OTA_OP_CONFIRM_HEALTHY  0x04
// OTA control notifications (device -> phone)
#define OTA_ACK_BEGIN     0x10
#define OTA_ACK_PROGRESS  0x11
#define OTA_ACK_END       0x12
#define OTA_ACK_CONFIRM   0x13
#define OTA_ERR           0x1E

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
void initBLE();
void ensureBLEStarted();
void shutdownBLE();
bool deviceIsIdle();
void enterIdleLightSleep();
esp_sleep_wakeup_cause_t lightSleepTick();
void updateTime();
void checkAlarm();
uint8_t readBatteryLevel();
void checkAndStartPartialSunrise();
void otaBegin(uint32_t totalSize, const uint8_t* md5, size_t md5Len);
void otaEnd();
void otaAbort(uint8_t errorCode);
void otaConfirmHealthy();
void otaSendControlNotify(uint8_t status, uint32_t value);
void otaCheckPendingValidation();
void otaServiceWatchdog();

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

    // If alarm/snooze is active, restart advertising to allow reconnection.
    if (sunriseActive || alarmSounding || isSnoozing) {
      Serial.println("Alarm/snooze active - restarting BLE advertising");
      delay(500);  // Brief delay before restarting
      startBLEAdvertising(WAKE_ALARM);
    } else {
      // Just stop advertising. Tearing down BLE + sleeping must NOT happen from
      // inside this callback (re-entrancy); loop()'s idle branch handles it.
      stopBLEAdvertising();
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

      // Reset the "alarm fired" flag - new alarm time means new cycle
      rtc_alarmFiredThisCycle = false;

      Serial.printf("BLE: Alarm time set to %02d:%02d (cycle reset)\n", alarmState.alarmHour, alarmState.alarmMinute);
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
          rtc_alarmFiredThisCycle = false;   // Reset - user is arming a new alarm cycle
          Serial.println("BLE: Alarm confirmed/armed (cycle reset)");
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
      // Seed the ESP32 RTC clock from the phone's wall-clock time. We encode it
      // as seconds-since-midnight (the date is irrelevant for a daily alarm).
      // The RTC then advances this value through light sleep, so the alarm no
      // longer depends on a RAM counter that froze while asleep. The phone
      // re-syncs on every connect, which zeroes out RTC drift.
      time_t secsSinceMidnight = (time_t)data[0] * 3600 + (time_t)data[1] * 60 + data[2];
      struct timeval tv = { .tv_sec = secsSinceMidnight, .tv_usec = 0 };
      settimeofday(&tv, nullptr);

      currentTime.hours = data[0];
      currentTime.minutes = data[1];
      currentTime.seconds = data[2];
      Serial.printf("BLE: Time synced to %02d:%02d:%02d\n",
                    currentTime.hours, currentTime.minutes, currentTime.seconds);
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

// OTA control channel: phone writes opcodes, device notifies acks/progress/errors.
class OtaControlCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    uint8_t* data = pChar->getData();
    size_t len = pChar->getLength();
    if (len < 1) return;

    switch (data[0]) {
      case OTA_OP_BEGIN: {
        // [op][uint32 size LE][16-byte md5]
        if (len < 5) { otaAbort(1); break; }
        uint32_t size = (uint32_t)data[1] | ((uint32_t)data[2] << 8) |
                        ((uint32_t)data[3] << 16) | ((uint32_t)data[4] << 24);
        const uint8_t* md5 = (len >= 21) ? &data[5] : nullptr;
        otaBegin(size, md5, (len >= 21) ? 16 : 0);
        break;
      }
      case OTA_OP_END:             otaEnd();            break;
      case OTA_OP_ABORT:           otaAbort(0);         break;
      case OTA_OP_CONFIRM_HEALTHY: otaConfirmHealthy(); break;
    }
  }
};

// OTA data channel: raw firmware bytes (write-without-response). Hot path - keep
// it minimal and only notify progress every OTA_ACK_INTERVAL bytes as a credit.
class OtaDataCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* pChar) {
    if (!otaInProgress) return;
    uint8_t* data = pChar->getData();
    size_t len = pChar->getLength();
    if (len == 0) return;

    size_t written = Update.write(data, len);
    if (written != len) {
      otaAbort(Update.getError());
      return;
    }
    otaBytesReceived += written;

    if (otaBytesReceived - otaLastAckBytes >= OTA_ACK_INTERVAL ||
        otaBytesReceived >= otaTotalSize) {
      otaLastAckBytes = otaBytesReceived;
      otaSendControlNotify(OTA_ACK_PROGRESS, otaBytesReceived);
      yield();  // let the BLE/flash tasks breathe so we don't trip the watchdog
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
  alarmState.alarmMaxBrightness = rtc_alarmMaxBrightness;
  alarmState.alarmHour = rtc_alarmHour;
  alarmState.alarmMinute = rtc_alarmMinute;
  alarmState.sunriseDuration = rtc_sunriseDuration;
  alarmState.alarmTone = rtc_alarmTone;
  alarmState.alarmEnabled = rtc_alarmEnabled;

  // Initialize tilt switch with internal pull-up
  pinMode(TILT_SWITCH_PIN, INPUT_PULLUP);
  attachInterrupt(digitalPinToInterrupt(TILT_SWITCH_PIN), shakeISR, CHANGE);
  Serial.println("Shake sensor initialized on GPIO 5");

  // Initialize LED (off by default)
  pinMode(LED_PIN, OUTPUT);
  analogWrite(LED_PIN, 0);

  // Initialize battery ADC
  pinMode(BATTERY_ADC_PIN, INPUT);

  // If we just booted a freshly flashed OTA image, arm the rollback watchdog
  // and advertise immediately so the phone can reconnect, read the new version,
  // and send CONFIRM_HEALTHY before the watchdog rolls us back.
  otaCheckPendingValidation();
  if (otaPendingValidation) {
    startBLEAdvertising(WAKE_ALARM);
  }

  // setup() only runs on a cold boot now (light sleep resumes inline in loop(),
  // it does not reboot). Stay idle with BLE torn down so the very first loop()
  // pass light-sleeps immediately; a shake brings BLE up, the timer tick fires
  // the alarm. No wake-cause branching needed.
  lastSecond = millis();
  Serial.println("Setup complete - shake device to start BLE advertising");
}

// ============== MAIN LOOP ==============
void loop() {
  unsigned long currentMillis = millis();

  // Roll back if a freshly flashed OTA image was never confirmed healthy
  otaServiceWatchdog();

  // Handle shake detection trigger
  if (shakeDetected) {
    shakeDetected = false;
    Serial.println("Shake detected!");

    if (!bleAdvertising && !deviceConnected && !sunriseActive && !alarmSounding && !isSnoozing) {
      // Start BLE advertising when not already advertising/connected and not in alarm/snooze
      startBLEAdvertising(WAKE_SHAKE);
    }
  }

  // Check BLE advertising timeout
  if (bleAdvertising && !deviceConnected) {
    unsigned long timeout = (currentWakeSource == WAKE_ALARM) ?
        BLE_ADVERTISE_TIMEOUT_ALARM : BLE_ADVERTISE_TIMEOUT_SHAKE;

    unsigned long now = millis();
    if (now > bleAdvertiseStartTime && (now - bleAdvertiseStartTime) > timeout) {
      // Keep advertising during an alarm or while a freshly flashed image is
      // awaiting CONFIRM_HEALTHY from the phone.
      if (alarmSounding || isSnoozing || sunriseActive || otaPendingValidation) {
        Serial.println("BLE advertising timeout - restarting (alarm/OTA-validation)");
        bleAdvertiseStartTime = millis();  // Reset timer, keep advertising
      } else {
        // Just stop advertising. loop()'s idle branch (below) tears down BLE
        // and light-sleeps on the next pass.
        stopBLEAdvertising();
        Serial.println("BLE advertising timeout");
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
      case 'd': stopBLEAdvertising(); break;  // force idle -> idle branch light-sleeps
      case 'v': Serial.printf("Battery: %d%%\n", readBatteryLevel()); break;
    }
  }

  // When nothing is happening, light-sleep one tick (keeps RTC time, wakes on
  // shake or timer). This is the single sleep authority for the whole sketch.
  if (deviceIsIdle()) {
    enterIdleLightSleep();
  }
}

// ============== BLE FUNCTIONS ==============
void initBLE() {
  BLEDevice::init("SunriseAlarm");
  BLEDevice::setMTU(517);  // allow large writes for OTA (negotiated down per phone)
  pServer = BLEDevice::createServer();
  pServer->setCallbacks(new ServerCallbacks());

  // Handle budget raised from 30 -> 50: 8 original chars + 3 OTA chars + their
  // descriptors would overflow 30 and silently fail to create.
  BLEService* pService = pServer->createService(BLEUUID(SERVICE_UUID), 50);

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

  // Firmware version characteristic (read) - app compares this for OTA
  pFwVersionChar = pService->createCharacteristic(
    FW_VERSION_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ
  );
  pFwVersionChar->setValue((uint8_t*)FIRMWARE_VERSION, strlen(FIRMWARE_VERSION));

  // OTA control characteristic (write + notify)
  pOtaControlChar = pService->createCharacteristic(
    OTA_CONTROL_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_NOTIFY
  );
  pOtaControlChar->setCallbacks(new OtaControlCallback());
  pOtaControlChar->addDescriptor(new BLE2902());

  // OTA data characteristic (write without response - the firmware byte stream)
  pOtaDataChar = pService->createCharacteristic(
    OTA_DATA_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE_NR
  );
  pOtaDataChar->setCallbacks(new OtaDataCallback());

  pService->start();
  Serial.printf("BLE service started (firmware %s)\n", FIRMWARE_VERSION);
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
  ensureBLEStarted();  // BLE is torn down while idle; bring it up before advertising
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

// ============== OTA FUNCTIONS ==============
void otaSendControlNotify(uint8_t status, uint32_t value) {
  if (!pOtaControlChar) return;
  uint8_t payload[5] = {
    status,
    (uint8_t)(value & 0xFF), (uint8_t)((value >> 8) & 0xFF),
    (uint8_t)((value >> 16) & 0xFF), (uint8_t)((value >> 24) & 0xFF)
  };
  pOtaControlChar->setValue(payload, sizeof(payload));
  pOtaControlChar->notify();
}

void otaBegin(uint32_t totalSize, const uint8_t* md5, size_t md5Len) {
  if (otaInProgress) Update.abort();

  if (!Update.begin(totalSize, U_FLASH)) {
    Serial.printf("OTA begin failed: %s\n", Update.errorString());
    otaSendControlNotify(OTA_ERR, Update.getError());
    return;
  }
  if (md5Len == 16) {
    char md5Hex[33];
    for (int i = 0; i < 16; i++) sprintf(&md5Hex[i * 2], "%02x", md5[i]);
    Update.setMD5(md5Hex);
  }
  otaInProgress = true;
  otaTotalSize = totalSize;
  otaBytesReceived = 0;
  otaLastAckBytes = 0;
  Serial.printf("OTA begin: %u bytes\n", totalSize);
  otaSendControlNotify(OTA_ACK_BEGIN, totalSize);
}

void otaEnd() {
  if (!otaInProgress) { otaSendControlNotify(OTA_ERR, 0xFF); return; }

  if (Update.end(true)) {  // true = verify size + MD5, then set boot partition
    Serial.println("OTA complete - rebooting into new image");
    otaSendControlNotify(OTA_ACK_END, otaBytesReceived);
    delay(200);  // let the notify flush before reboot
    esp_restart();
  } else {
    Serial.printf("OTA end failed: %s\n", Update.errorString());
    otaInProgress = false;
    otaSendControlNotify(OTA_ERR, Update.getError());
  }
}

void otaAbort(uint8_t errorCode) {
  if (otaInProgress) Update.abort();
  otaInProgress = false;
  otaBytesReceived = 0;
  otaLastAckBytes = 0;
  Serial.printf("OTA aborted (err %d)\n", errorCode);
  otaSendControlNotify(OTA_ERR, errorCode);
}

void otaConfirmHealthy() {
  // Phone reconnected and read the new version -> mark this image valid so the
  // bootloader keeps it (cancels the pending rollback).
  if (esp_ota_mark_app_valid_cancel_rollback() == ESP_OK) {
    otaPendingValidation = false;
    Serial.println("OTA image confirmed healthy - rollback cancelled");
    otaSendControlNotify(OTA_ACK_CONFIRM, 0);
  } else {
    Serial.println("OTA confirm failed");
    otaSendControlNotify(OTA_ERR, 0xFE);
  }
}

void otaCheckPendingValidation() {
  // Called once at boot. If we're running a freshly-flashed image that hasn't
  // been confirmed yet, arm a watchdog that rolls back if no CONFIRM_HEALTHY arrives.
  const esp_partition_t* running = esp_ota_get_running_partition();
  esp_ota_img_states_t state;
  if (esp_ota_get_state_partition(running, &state) != ESP_OK) return;

  if (state == ESP_OTA_IMG_PENDING_VERIFY) {
    otaPendingValidation = true;
    otaValidationDeadline = millis() + OTA_VALIDATION_TIMEOUT;
    Serial.println("Booted a pending-verify OTA image - awaiting CONFIRM_HEALTHY");
  }
}

void otaServiceWatchdog() {
  if (!otaPendingValidation) return;
  if ((long)(millis() - otaValidationDeadline) >= 0) {
    Serial.println("OTA not confirmed in time - rolling back to previous image");
    if (esp_ota_check_rollback_is_possible()) {
      esp_ota_mark_app_invalid_rollback_and_reboot();  // does not return
    } else {
      otaPendingValidation = false;  // nothing to roll back to; drop the guard
    }
  }
}

// ============== TIME FUNCTIONS ==============
void updateTime() {
  // Derive the clock from the RTC (advances across light sleep) rather than
  // hand-counting in loop(), which froze while asleep and lost the alarm.
  // gmtime_r ignores timezone; we seeded the RTC with local seconds-since-midnight.
  time_t now = time(nullptr);
  struct tm t;
  gmtime_r(&now, &t);
  currentTime.hours = t.tm_hour % 24;   // wrap a multi-day epoch back to a daily clock
  currentTime.minutes = t.tm_min;
  currentTime.seconds = t.tm_sec;
}

void checkAlarm() {
  // Only auto-start sunrise if alarm was confirmed this session and it hasn't
  // already fired this cycle (the latter guards against re-firing every second
  // while the wall-clock sits inside the sunrise window).
  if (alarmState.alarmEnabled && alarmConfirmedThisSession && !rtc_alarmFiredThisCycle && !sunriseActive) {
    int alarmMinutes = alarmState.alarmHour * 60 + alarmState.alarmMinute;
    int currentMinutes = currentTime.hours * 60 + currentTime.minutes;
    int sunriseStartMinutes = alarmMinutes - alarmState.sunriseDuration;

    if (sunriseStartMinutes < 0) sunriseStartMinutes += 24 * 60;

    // Calculate how far into sunrise window we are
    int minutesSinceSunriseStart = currentMinutes - sunriseStartMinutes;
    if (minutesSinceSunriseStart < 0) minutesSinceSunriseStart += 24 * 60;

    // If we're at the exact start time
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
// The device light-sleeps (not deep-sleeps) when idle so RAM + the RTC clock
// survive and the alarm never loses time. BLE is torn down before sleeping so
// the Bluetooth controller can't hold a power-management lock that would block
// light sleep entry (and so each wake re-inits BLE fresh, like the old reboot).

void ensureBLEStarted() {
  if (bleInitialized) return;
  initBLE();
  bleInitialized = true;
}

void shutdownBLE() {
  if (!bleInitialized) return;
  if (bleAdvertising) stopBLEAdvertising();
  BLEDevice::deinit(true);
  bleInitialized = false;
  // Pointers are now dangling - null them so guarded users (e.g. notifyAlarmStatus) bail out.
  pServer = nullptr;
  pAlarmMaxBrightnessChar = nullptr;
  pAlarmTimeChar = nullptr;
  pSunriseDurationChar = nullptr;
  pCommandChar = nullptr;
  pBatteryChar = nullptr;
  pTimeChar = nullptr;
  pAlarmToneChar = nullptr;
  pAlarmStatusChar = nullptr;
  pFwVersionChar = nullptr;
  pOtaControlChar = nullptr;
  pOtaDataChar = nullptr;
}

// Idle = nothing the device needs to stay awake for. After a shake (GPIO wake)
// we stay awake for SHAKE_WINDOW so the ISR can count the full trigger pattern
// instead of re-sleeping after the first edge.
bool deviceIsIdle() {
  if (deviceConnected || bleAdvertising || sunriseActive || alarmSounding ||
      isSnoozing || otaInProgress || otaPendingValidation) {
    return false;
  }
  if (millis() - lastGpioWakeTime <= SHAKE_WINDOW) {
    return false;
  }
  return true;
}

esp_sleep_wakeup_cause_t lightSleepTick() {
  // Wake on the tilt switch going LOW (shake) or on the timer (re-check alarm).
  // Light-sleep GPIO wake on the C3 uses gpio_wakeup_enable + the no-arg enabler.
  gpio_wakeup_enable((gpio_num_t)TILT_SWITCH_PIN, GPIO_INTR_LOW_LEVEL);
  esp_sleep_enable_gpio_wakeup();
  esp_sleep_enable_timer_wakeup(LIGHT_SLEEP_TICK_US);
  esp_light_sleep_start();  // returns inline after wake; RAM + RTC intact
  return esp_sleep_get_wakeup_cause();
}

void enterIdleLightSleep() {
  shutdownBLE();
  analogWrite(LED_PIN, 0);

  esp_sleep_wakeup_cause_t cause = lightSleepTick();
  if (cause == ESP_SLEEP_WAKEUP_GPIO) {
    lastGpioWakeTime = millis();  // keep awake long enough for the shake ISR to count
  }

  // Refresh time from the RTC and fire the alarm if the window arrived while idle.
  updateTime();
  checkAlarm();
  lastSecond = millis();  // resync the loop tick so it doesn't immediately double-fire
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

  // Lock the duration at the start of sunrise
  activeSunriseDuration = alarmState.sunriseDuration;

  // Set the start time in the past to account for elapsed time
  sunriseStartTime = millis() - elapsedMs;

  // Immediately update the LED to the correct brightness
  unsigned long duration = (unsigned long)activeSunriseDuration * 60 * 1000;
  int brightness = 0;

  if (elapsedMs >= duration) {
    // Already past sunrise duration - go straight to full brightness
    brightness = alarmState.alarmMaxBrightness;
    fullBrightnessReachedTime = millis();
    alarmSounding = true;
    Serial.println("Sunrise already complete - alarm sounding");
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
      brightness = 13;
    }
  }

  analogWrite(LED_PIN, brightness);
  Serial.printf("LED ON: brightness=%d (elapsed=%lu ms, duration=%d min, maxBright=%d)\n",
                brightness, elapsedMs, activeSunriseDuration, alarmState.alarmMaxBrightness);

  notifyAlarmStatus();
}

// Check if we should be in the middle of a sunrise and start if so
void checkAndStartPartialSunrise() {
  if (!alarmState.alarmEnabled || !alarmConfirmedThisSession || sunriseActive) return;

  int alarmMinutes = alarmState.alarmHour * 60 + alarmState.alarmMinute;
  int currentMinutes = currentTime.hours * 60 + currentTime.minutes;
  int sunriseStartMinutes = alarmMinutes - alarmState.sunriseDuration;

  if (sunriseStartMinutes < 0) sunriseStartMinutes += 24 * 60;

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

  sunriseStartTime = millis() - elapsedMs;

  unsigned long snoozeDuration = (unsigned long)SNOOZE_SUNRISE_DURATION * 60 * 1000;
  int brightness = 0;

  if (elapsedMs >= snoozeDuration) {
    brightness = alarmState.alarmMaxBrightness;
    fullBrightnessReachedTime = millis();
    alarmSounding = true;
    Serial.println("Snooze sunrise complete - alarm sounding");
    if (!deviceConnected && !bleAdvertising) {
      startBLEAdvertising(WAKE_ALARM);
    }
  } else {
    float progress = (float)elapsedMs / snoozeDuration;
    float easedProgress = progress * progress;
    brightness = (int)(easedProgress * alarmState.alarmMaxBrightness);

    if (brightness < 13) {
      brightness = 13;
    }

    if (!deviceConnected && !bleAdvertising) {
      Serial.println("Starting BLE advertising for snooze period");
      startBLEAdvertising(WAKE_ALARM);
    }
  }

  analogWrite(LED_PIN, brightness);
  Serial.printf("Snooze LED: brightness=%d (elapsed=%lu ms)\n", brightness, elapsedMs);

  notifyAlarmStatus();
}

void stopAlarm() {
  Serial.println("stopAlarm() called");

  // Only mark alarm as fired if an alarm was actually active
  // This prevents the app's sync-stop command from falsely marking the cycle as complete
  bool wasAlarmActive = sunriseActive || alarmSounding || isSnoozing;

  sunriseActive = false;
  alarmSounding = false;
  isSnoozing = false;
  alarmConfirmedThisSession = false;  // Require re-confirmation for next alarm

  if (wasAlarmActive) {
    rtc_alarmFiredThisCycle = true;
    Serial.println("Alarm cycle marked as fired");
  }

  // Turn off LED
  analogWrite(LED_PIN, 0);
  Serial.println("LED OFF");

  notifyAlarmStatus();

  // No sleep here. Clearing the flags above makes the device idle, so loop()'s
  // idle branch tears down BLE and light-sleeps on its next pass.
}

void updateSunriseEffect() {
  unsigned long elapsed = millis() - sunriseStartTime;

  uint8_t effectiveDuration = isSnoozing ? SNOOZE_SUNRISE_DURATION : activeSunriseDuration;
  unsigned long duration = (unsigned long)effectiveDuration * 60 * 1000;

  if (elapsed >= duration) {
    // Sunrise complete - at full brightness
    analogWrite(LED_PIN, alarmState.alarmMaxBrightness);

    if (fullBrightnessReachedTime == 0) {
      fullBrightnessReachedTime = millis();
      alarmSounding = true;

      if (isSnoozing) {
        Serial.println("Snooze sunrise complete - alarm sounding again");
        isSnoozing = false;
      } else {
        Serial.println("Sunrise complete - alarm sounding, waiting for phone");
      }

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
    // Sunrise in progress - gradually increase brightness
    float progress = (float)elapsed / duration;
    float easedProgress = progress * progress;
    int brightness = (int)(easedProgress * alarmState.alarmMaxBrightness);
    analogWrite(LED_PIN, brightness);
  }
}
