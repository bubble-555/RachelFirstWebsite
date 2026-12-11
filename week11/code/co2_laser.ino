// =============================================================
//  ESP32 (Adafruit Feather) -> Processing, 2 channels
//  Sends one line per reading:   co2,distance\n     e.g.  412,350
//    co2      = JW01 reading (ppm, rises when you blow on it)
//    distance = VL53L0X laser distance in mm (2000 = nothing in front)
//
//  Library needed: "VL53L0X" by Pololu  (Sketch > Include Library > Manage Libraries)
//
//  Wiring
//    JW01:     +5 -> USB pin,  G -> GND,
//              B  -> 1k -> GPIO 27 -> 2k -> GND   (same divider as the test)
//    VL53L0X:  VIN -> 3V,  GND -> GND,  SDA -> SDA,  SCL -> SCL
// =============================================================

#include <Wire.h>
#include <VL53L0X.h>

#define CO2_RX 27   // the pin that worked in the test
#define CO2_TX 17   // not used

VL53L0X laser;
int co2 = 0;        // last good CO2 reading (the JW01 only sends about once a second)

void setup() {
  Serial.begin(115200);
  Serial2.begin(9600, SERIAL_8N1, CO2_RX, CO2_TX);

  Wire.begin();     // Feather: SDA and SCL pins
  laser.setTimeout(500);
  if (!laser.init()) {
    while (true) {
      Serial.println("# VL53L0X not found - check SDA, SCL, 3V, GND");
      delay(1000);
    }
  }
  laser.startContinuous();
}

// read every complete 6-byte frame waiting from the JW01
void readCo2() {
  while (Serial2.available() >= 6) {
    if (Serial2.peek() != 0x2C) {   // not the start of a frame, skip a byte
      Serial2.read();
      continue;
    }
    uint8_t b[6];
    Serial2.readBytes(b, 6);
    uint8_t sum = b[0] + b[1] + b[2] + b[3] + b[4];
    if (sum == b[5]) co2 = b[1] * 256 + b[2];
  }
}

void loop() {
  readCo2();

  int mm = laser.readRangeContinuousMillimeters();
  if (laser.timeoutOccurred() || mm > 2000) mm = 2000;   // nothing there = far away

  Serial.print(co2);
  Serial.print(',');
  Serial.println(mm);

  delay(10);
}
