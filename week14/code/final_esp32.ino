// =============================================================
//  Final: 4-sensor instrument   ESP32 (Adafruit Feather) -> Processing
//
//  Sends one line per reading, 8 numbers:
//    b1,b2,b3,b4,pitch,joyX,joyY,knob
//    e.g.  0,1,0,0,230,2010,1987,3050
//
//    b1..b4   = buttons, 1 = pressed
//    pitch    = how far the scale is moved up, sent as a distance in mm:
//               2000 = not moved, 440 = one step ... 60 = five steps.
//               It comes from the ultrasonic distance sensor, a second knob,
//               or the VL53L0X laser sensor - see PITCH_SOURCE below.
//    joyX/Y   = joystick, 0..4095 (about 2000 when you let go)
//    knob     = potentiometer, 0..4095
//
//  Libraries needed (both already installed): "VL53L0X" by Pololu, "Adafruit NeoPixel"
//
//  LED strips (extra, not one of the 4 sensors): 3 strips of 10 LEDs, standing
//  side by side like level meters. More LEDs lit = more of that parameter.
//    strip 1 = pitch (how far the scale is moved up)
//    strip 2 = joystick left/right (filter)
//    strip 3 = knob (wave shape)
//    Press a button -> all three flash in the colour of that note, then fade.
//  Only one strip? Set THREE_STRIPS to false (12 LEDs, 3 per button).
//
//  Wiring
//    Buttons:   one leg -> GPIO 14 / 32 / 15 / 33,  other leg -> GND
//               (no resistors needed, see USE_PULLUP below)
//    Ultrasonic (HC-SR04): VCC -> 3V,  GND -> GND,  Trig -> GPIO 27,  Echo -> A4
//               (if it stays at 2000 on 3V it needs 5V: VCC -> USB pin, and then
//                Echo -> 1k resistor -> A4 -> 2k resistor -> GND, to protect the ESP32)
//    (pitch knob instead:  left leg -> 3V,  right leg -> GND,  middle leg -> A3)
//    (VL53L0X instead:     VIN -> 3V,  GND -> GND,  SDA -> SDA,  SCL -> SCL)
//    Joystick:  + -> 3V,  GND -> GND,  X -> A0,  Y -> A1
//    Knob:      left leg -> 3V,  right leg -> GND,  middle leg -> A2
//    LED strips: 5V -> USB pin (NOT 3V),  GND -> GND,  start at the arrow's tail
//               DIN of strip 1 -> GPIO 21,  strip 2 -> GPIO 13,  strip 3 -> A5
// =============================================================

#include <Wire.h>
#include <VL53L0X.h>
#include <Adafruit_NeoPixel.h>

// true  = button between the pin and GND, no resistor (easiest)
// false = the wiring from the 4Buttons class exercise (button to 3V + resistor to GND)
#define USE_PULLUP true

const int NUM_BUTTONS = 4;
const int BTN[NUM_BUTTONS] = {14, 32, 15, 33};

#define JOY_X A0
#define JOY_Y A1
#define KNOB  A2
#define PITCH_KNOB A3
#define TRIG_PIN 27
#define ECHO_PIN A4

// What moves the scale up?
//   1 = ultrasonic distance sensor (hand closer = higher)
//   2 = a second knob on A3
//   3 = VL53L0X laser distance sensor (hand closer = higher)
#define PITCH_SOURCE 1

int recent[3] = {2000, 2000, 2000};   // last 3 ultrasonic readings

// one ultrasonic reading in mm (2000 = nothing in front)
int readUltrasonic() {
  digitalWrite(TRIG_PIN, LOW);
  delayMicroseconds(2);
  digitalWrite(TRIG_PIN, HIGH);
  delayMicroseconds(10);
  digitalWrite(TRIG_PIN, LOW);
  unsigned long echo = pulseIn(ECHO_PIN, HIGH, 12000);   // give up after 12 ms (about 2 m)
  int now = (echo == 0) ? 2000 : (int)(echo * 0.1715);   // sound travels there and back
  if (now > 2000) now = 2000;

  // ultrasonic readings jump around, so use the middle one of the last three
  recent[0] = recent[1];
  recent[1] = recent[2];
  recent[2] = now;
  int a = recent[0], b = recent[1], c = recent[2];
  return max(min(a, b), min(max(a, b), c));
}

VL53L0X laser;
bool laserOK = false;
unsigned long lastLaserTry = 0;

// look for the laser sensor; called again every 4 seconds until it answers
void findLaser() {
  lastLaserTry = millis();
  laserOK = laser.init();
  if (laserOK) {
    laser.setMeasurementTimingBudget(20000);   // faster readings, so buttons feel quick
    laser.startContinuous();
    Serial.println("# VL53L0X found");
  } else {
    // keep going without it, so the other three sensors still work.
    // Ask every I2C address whether anything is there, to tell a wiring
    // problem (nothing answers) from a different kind of sensor (something answers).
    Serial.print("# VL53L0X not found. Devices answering on SDA/SCL:");
    int count = 0;
    for (int address = 1; address < 127; address++) {
      Wire.beginTransmission(address);
      if (Wire.endTransmission() == 0) {
        Serial.print(" 0x");
        Serial.print(address, HEX);
        count++;
      }
    }
    if (count == 0) Serial.print(" none");
    Serial.println();
  }
}

// ---------- LED strips ----------
#define THREE_STRIPS true         // false = one strip of 12 LEDs on GPIO 21

const int LEDS_PER_STRIP = 10;    // change to 5 or 15 if your strips are different
const int METER_HUES[3] = {190, 40, 300};              // resting colour of each meter
const int LEDS_PER_BUTTON = 3;    // one-strip version only
const int FADE_MS = 900;                               // how long a flash takes to fade out
const int HUES[NUM_BUTTONS] = {190, 265, 330, 40};      // same colours as on the screen

#if THREE_STRIPS
Adafruit_NeoPixel strips[3] = {
  Adafruit_NeoPixel(LEDS_PER_STRIP, 21, NEO_GRB + NEO_KHZ800),
  Adafruit_NeoPixel(LEDS_PER_STRIP, 13, NEO_GRB + NEO_KHZ800),
  Adafruit_NeoPixel(LEDS_PER_STRIP, A5, NEO_GRB + NEO_KHZ800)
};
const int NUM_STRIPS = 3;
#else
Adafruit_NeoPixel strips[1] = {
  Adafruit_NeoPixel(NUM_BUTTONS * LEDS_PER_BUTTON, 21, NEO_GRB + NEO_KHZ800)
};
const int NUM_STRIPS = 1;
#endif

float glow[NUM_BUTTONS];          // 1 right after a press, fades to 0
bool wasPressed[NUM_BUTTONS];
int lastButton = 0;               // which note was played last
unsigned long lastFrame = 0;

void setup() {
  Serial.begin(115200);

  for (int i = 0; i < NUM_BUTTONS; i++) {
    pinMode(BTN[i], USE_PULLUP ? INPUT_PULLUP : INPUT);
  }
  pinMode(JOY_X, INPUT);
  pinMode(JOY_Y, INPUT);
  pinMode(KNOB, INPUT);

  for (int n = 0; n < NUM_STRIPS; n++) {
    strips[n].begin();
    strips[n].setBrightness(70);  // keep it low: the strips are powered from USB
    strips[n].show();
  }
  lastFrame = millis();

  pinMode(PITCH_KNOB, INPUT);
  pinMode(TRIG_PIN, OUTPUT);
  pinMode(ECHO_PIN, INPUT);
  if (PITCH_SOURCE == 3) {
    Wire.begin();     // Feather: SDA and SCL pins
    laser.setTimeout(100);
    findLaser();
  }
}

void loop() {
  // buttons
  for (int i = 0; i < NUM_BUTTONS; i++) {
    int raw = digitalRead(BTN[i]);
    bool pressed = USE_PULLUP ? (raw == LOW) : (raw == HIGH);
    if (pressed && !wasPressed[i]) {              // new press -> flash
      glow[i] = 1;
      lastButton = i;
    }
    wasPressed[i] = pressed;
    Serial.print(pressed);
    Serial.print(',');
  }

  // pitch: from the ultrasonic sensor, the knob or the laser
  int mm = 2000;
  if (PITCH_SOURCE == 1) {
    mm = readUltrasonic();
    delay(15);                    // let the last echo die away
  } else if (PITCH_SOURCE == 2) {
    // turn the knob into 6 clear steps (0..5), then into the same numbers
    // the laser would send, so Processing does not need to change
    int steps = round(analogRead(PITCH_KNOB) / 4095.0 * 5);
    if (steps > 0) mm = 440 - (steps - 1) * 95;
    delay(10);
  } else if (laserOK) {
    mm = laser.readRangeContinuousMillimeters();
    if (laser.timeoutOccurred() || mm > 2000) mm = 2000;   // nothing there = far away
  } else {
    delay(10);
    if (millis() - lastLaserTry > 4000) findLaser();   // plugged in later? try again
  }
  Serial.print(mm);
  Serial.print(',');

  // joystick and knob
  int joyX = analogRead(JOY_X);
  int joyY = analogRead(JOY_Y);
  int knob = analogRead(KNOB);
  Serial.print(joyX);
  Serial.print(',');
  Serial.print(joyY);
  Serial.print(',');
  Serial.println(knob);

  updateStrips(mm, joyX, knob);
}

void updateStrips(int mm, int joyX, int knob) {
  unsigned long now = millis();
  float fade = (now - lastFrame) / (float)FADE_MS;
  lastFrame = now;
  for (int i = 0; i < NUM_BUTTONS; i++) glow[i] = max(0.0f, glow[i] - fade);

#if THREE_STRIPS
  // how full each meter is, 0..1
  float meter[3];
  int shift = 0;                                  // same 0..5 steps as in Processing
  if (mm < 450) shift = round(map(constrain(mm, 60, 450), 60, 450, 50, 10) / 10.0);
  meter[0] = shift / 5.0;
  meter[1] = joyX / 4095.0;
  meter[2] = knob / 4095.0;

  // the flash of the last note, laid over all three meters
  float g = glow[lastButton];
  uint32_t flash = strips[0].ColorHSV(HUES[lastButton] * 65536L / 360, 255, (int)(g * 255));

  for (int n = 0; n < 3; n++) {
    int lit = round(meter[n] * LEDS_PER_STRIP);
    uint32_t rest = strips[n].ColorHSV(METER_HUES[n] * 65536L / 360, 200, 70);
    for (int k = 0; k < LEDS_PER_STRIP; k++) {
      uint32_t base = (k < lit) ? rest : 0;
      // per colour channel, show whichever is brighter: the meter or the flash
      uint8_t r = max((base >> 16) & 255, (flash >> 16) & 255);
      uint8_t gr = max((base >> 8) & 255, (flash >> 8) & 255);
      uint8_t bl = max(base & 255, flash & 255);
      strips[n].setPixelColor(k, strips[n].gamma32(strips[n].Color(r, gr, bl)));
    }
    strips[n].show();
  }
#else
  // one strip: each button owns 3 LEDs; hand closer -> brighter
  float closeness = constrain((450 - mm) / 390.0, 0.0, 1.0);
  float level = 0.35 + 0.65 * closeness;
  for (int i = 0; i < NUM_BUTTONS; i++) {
    float v = (0.06 + 0.94 * glow[i]) * level;         // 0.06 = faint resting glow
    uint32_t c = strips[0].gamma32(strips[0].ColorHSV(HUES[i] * 65536L / 360, 255, (int)(v * 255)));
    for (int k = 0; k < LEDS_PER_BUTTON; k++) {
      strips[0].setPixelColor(i * LEDS_PER_BUTTON + k, c);
    }
  }
  strips[0].show();
#endif
}
