// =============================================================
//  Final: 4-sensor instrument (built on the piano_keyboard class example)
//
//    4 buttons      -> play 4 notes of a pentatonic scale
//    ultrasonic     -> hand over the sensor = a soft low drone starts;
//                      hand closer = the drone and the whole scale move up,
//                      step by step (notes that are still ringing follow too)
//    joystick       -> left/right = filter (dark ... bright)
//                      up/down    = release (short ... long ringing)
//    knob           -> wave shape: soft sine ... sharp square
//
//  ESP32 sends lines like:  0,1,0,0,230,2010,1987,3050
//                           b1,b2,b3,b4,pitch,joyX,joyY,knob
//
//  Keys:  Esc  quit (the sketch runs full screen)
//         h  show / hide the numbers
//         p  save a screenshot into /screenshots
//
//  No ESP32 connected? Test mode:
//         a s d f = the 4 buttons         mouse X / Y = joystick
//         UP / DOWN = hand closer / farther     LEFT / RIGHT = knob
// =============================================================

import processing.serial.*;
import processing.sound.*;

// ---------- settings to tune ----------
int PORT_INDEX = -1;        // -1 = find the ESP32 automatically; or type the number from the console list
float NEAR = 60;            // mm - closest hand position (highest notes)
float FAR  = 450;           // mm - farther than this = no shift
float LOW_CUT  = 200;       // Hz - filter when the joystick is fully one way
float HIGH_CUT = 8000;      // Hz - filter when it is fully the other way
float MIN_RELEASE = 0.1;    // seconds
float MAX_RELEASE = 3.0;    // seconds
boolean FLIP_JOY_X = false; // set to true if left/right feels backwards
boolean FLIP_JOY_Y = false; // set to true if up/down feels backwards

float attackTime = 0.02;
float sustainTime = 0.05;
float sustainLevel = 0.5;

// ---------- notes ----------
int N = 4;                              // number of buttons
int[] scale = {0, 2, 4, 7, 9};          // pentatonic: C D E G A
int BASE_MIDI = 60;                     // C4
int MAX_SHIFT = 5;                      // 5 steps up = one octave
int S = scale.length;                   // notes in the scale

// ---------- sound: one voice per button, like the class example ----------
SinOsc[] sine = new SinOsc[N];
SqrOsc[] square = new SqrOsc[N];
Env[] env1 = new Env[N];
Env[] env2 = new Env[N];
LowPass[] filter1 = new LowPass[N];
LowPass[] filter2 = new LowPass[N];
SinOsc drone;             // the low note you hear while your hand is over the sensor
float DRONE_VOLUME = 0.22;
float droneAmp = 0;
float droneFreq = 130;

// ---------- raw values from the ESP32 ----------
Serial port;
boolean useMouse = false;
boolean[] btn = new boolean[N];
boolean[] keyBtn = new boolean[N];      // test-mode keys
boolean[] wasDown = new boolean[N];
boolean[] wired = new boolean[N];        // is the filter of voice i connected yet?
float distRaw = 2000;
float joyX = 2048, joyY = 2048;
float knobRaw = 0;

// ---------- smoothed parameters ----------
float cutoff = 1200;      // Hz
float release = 0.5;      // seconds
float blend = 0;          // 0 = sine, 1 = square
float distSmooth = 2000;
int shift = 0;            // 0..MAX_SHIFT scale steps
float shiftSmooth = 0;    // for the picture

// ---------- picture ----------
float[] pulse = new float[N];           // 1 right after a note, fades to 0
float[] hues = {190, 265, 330, 40};     // cyan, violet, pink, amber
ArrayList<float[]> rings = new ArrayList<float[]>();   // x, y, radius, alpha, hue
ArrayList<float[]> sparks = new ArrayList<float[]>();  // x, y, speedX, speedY, life, hue, size
PImage glow;                            // soft round light, drawn behind each orb
int lastNote = 0;                       // which button was played last
boolean showNumbers = true;
boolean FULL_SCREEN = true;             // false = a 1000 x 600 window
float u = 1;                            // 1 on a 600-pixel-high window; everything is drawn in these units

void settings() {
  if (FULL_SCREEN) fullScreen();
  else size(1000, 600);
  pixelDensity(1);      // keeps the picture smooth
}

void setup() {
  u = height / 600.0;
  colorMode(HSB, 360, 100, 100, 100);
  rectMode(CENTER);
  imageMode(CENTER);
  background(0);
  glow = makeGlow(128);

  drone = new SinOsc(this);
  drone.play();
  drone.amp(0);

  for (int i = 0; i < N; i++) {
    sine[i] = new SinOsc(this);
    square[i] = new SqrOsc(this);
    env1[i] = new Env(this);
    env2[i] = new Env(this);
    filter1[i] = new LowPass(this);
    filter2[i] = new LowPass(this);
  }

  String[] ports = Serial.list();
  printArray(ports);
  int index = PORT_INDEX;
  if (index < 0) {
    // the ESP32 shows up with "usb" or "SLAB" in its name
    for (int i = 0; i < ports.length; i++) {
      String name = ports[i].toLowerCase();
      if (name.contains("usb") || name.contains("slab")) {
        index = i;
        break;
      }
    }
  }
  if (index >= 0 && index < ports.length) {
    try {
      port = new Serial(this, ports[index], 115200);
      port.bufferUntil('\n');
      println("Connected to " + ports[index]);
    } catch (Exception e) {
      useMouse = true;
    }
  } else {
    useMouse = true;
  }
  if (useMouse) println("No ESP32 -> test mode (keys a s d f, mouse, arrow keys)");
}

void serialEvent(Serial p) {
  String line = p.readStringUntil('\n');
  if (line == null) return;
  String[] v = split(trim(line), ',');
  if (v.length != N + 4) return;        // ignore messages like "# VL53L0X not found"
  float[] f = float(v);
  for (int i = 0; i < f.length; i++) {
    if (Float.isNaN(f[i])) return;
  }
  for (int i = 0; i < N; i++) btn[i] = f[i] > 0.5;
  distRaw = f[N];
  joyX    = f[N + 1];
  joyY    = f[N + 2];
  knobRaw = f[N + 3];
}

void draw() {
  if (useMouse) {
    joyX = map(mouseX, 0, width, 0, 4095);
    joyY = map(mouseY, height, 0, 0, 4095);
  }

  // ---- joystick -> filter and release ----
  float jx = constrain(joyX / 4095.0, 0, 1);
  float jy = constrain(joyY / 4095.0, 0, 1);
  if (FLIP_JOY_X) jx = 1 - jx;
  if (FLIP_JOY_Y) jy = 1 - jy;
  float targetCut = LOW_CUT * pow(HIGH_CUT / LOW_CUT, jx);   // even steps for the ear
  cutoff  = lerp(cutoff, targetCut, 0.2);
  release = lerp(release, map(jy, 0, 1, MIN_RELEASE, MAX_RELEASE), 0.2);

  // ---- knob -> wave shape ----
  blend = lerp(blend, constrain(knobRaw / 4095.0, 0, 1), 0.2);

  // ---- distance -> how many steps the scale moves up ----
  distSmooth = lerp(distSmooth, distRaw, 0.3);
  if (distSmooth >= FAR) {
    shift = 0;
  } else {
    float d = constrain(distSmooth, NEAR, FAR);
    shift = round(map(d, NEAR, FAR, MAX_SHIFT, 1));
  }
  shiftSmooth = lerp(shiftSmooth, shift, 0.15);

  // ---- distance -> sound, all the time (not only when a button is pressed) ----
  // the drone: fades in while a hand is over the sensor, one octave below button 1
  boolean handOver = distSmooth < FAR;
  droneAmp  = lerp(droneAmp, handOver ? DRONE_VOLUME : 0, 0.08);
  droneFreq = lerp(droneFreq, noteFreq(0) / 2, 0.25);
  drone.amp(droneAmp);
  drone.freq(droneFreq);
  // notes that are still ringing move with the hand too
  for (int i = 0; i < N; i++) {
    sine[i].freq(noteFreq(i));
    square[i].freq(noteFreq(i));
  }

  for (int i = 0; i < N; i++) {
    filter1[i].freq(cutoff);
    filter2[i].freq(cutoff);
  }

  // ---- buttons -> play a note once per press ----
  for (int i = 0; i < N; i++) {
    boolean down = btn[i] || keyBtn[i];
    if (down && !wasDown[i]) playNote(i);
    wasDown[i] = down;
  }

  drawPicture();
  if (showNumbers) drawNumbers();
}

// frequency of button i, after the hand has shifted the scale
float noteFreq(int i) {
  int step = i + shift;
  int midi = BASE_MIDI + 12 * (step / S) + scale[step % S];
  return 440 * pow(2, (midi - 69) / 12.0);
}

void playNote(int i) {
  float f = noteFreq(i);

  sine[i].play(f, 0.35 * (1 - blend));
  env1[i].play(sine[i], attackTime, sustainTime, sustainLevel, release);
  if (!wired[i]) filter1[i].process(sine[i]);    // connect the filter only once

  square[i].play(f, 0.15 * blend);
  env2[i].play(square[i], attackTime, sustainTime, sustainLevel, release);
  if (!wired[i]) filter2[i].process(square[i]);
  wired[i] = true;

  pulse[i] = 1;
  lastNote = i;
  rings.add(new float[] { shapeX(i), shapeY(), 50 * u, 70, hues[i] });
  for (int k = 0; k < 36; k++) {          // a burst of sparks
    float angle = random(TWO_PI);
    float speed = random(1, 5) * u;
    sparks.add(new float[] { shapeX(i), shapeY(), cos(angle) * speed, sin(angle) * speed,
      1, hues[i], random(3, 9) * u });
  }
}

float shapeX(int i) {
  return width * (i + 0.5) / N;
}

float shapeY() {
  return stepY(shiftSmooth);
}

// height on the screen of pitch step 0..5
float stepY(float step) {
  return height * 0.74 - step * height * 0.1;
}

// a soft white dot that fades out towards its edge
PImage makeGlow(int n) {
  PImage g = createImage(n, n, ARGB);
  g.loadPixels();
  for (int y = 0; y < n; y++) {
    for (int x = 0; x < n; x++) {
      float d = dist(x, y, n / 2.0, n / 2.0) / (n / 2.0);
      int a = (d >= 1) ? 0 : int(pow(1 - d, 2.2) * 255);
      g.pixels[y * n + x] = (a << 24) | 0xFFFFFF;
    }
  }
  g.updatePixels();
  return g;
}

// What you see = what you control:
//   which orb flashes       = which button
//   height of the orbs      = pitch (6 faint lines = the 6 steps)
//   the wave line           = knob: smooth sine ... blocky square; orbs go round ... square too
//   dull ... vivid, bigger glow = filter
//   short ... long trails and sparks = release
void drawPicture() {
  float bright = map(log(cutoff), log(LOW_CUT), log(HIGH_CUT), 0, 1);
  float sat = 35 + 65 * bright;
  float fade = 1.0 / (release * 60 + 12);       // how much everything fades per frame

  // long release = the old frames fade slowly = long trails
  noStroke();
  fill(232, 70, 7, map(release, MIN_RELEASE, MAX_RELEASE, 42, 8));
  rect(width / 2, height / 2, width, height);

  // the 6 pitch steps as faint lines, the current one a little brighter
  strokeWeight(max(1, u));
  for (int step = 0; step <= MAX_SHIFT; step++) {
    stroke(0, 0, 100, step == shift ? 22 + 250 * droneAmp : 7);   // glows with the drone
    line(70 * u, stepY(step), width - 70 * u, stepY(step));
  }

  drawWave(sat);

  // sparks drift, float up and fade
  noStroke();
  for (int k = sparks.size() - 1; k >= 0; k--) {
    float[] p = sparks.get(k);
    fill(p[5], sat, 100, p[4] * 85);
    ellipse(p[0], p[1], p[6] * p[4], p[6] * p[4]);
    p[0] += p[2];
    p[1] += p[3];
    p[2] *= 0.97;
    p[3] = p[3] * 0.97 - 0.03 * u;
    p[4] -= fade;
    if (p[4] <= 0) sparks.remove(k);
  }

  // one thin ring per note
  noFill();
  strokeWeight(2 * u);
  for (int r = rings.size() - 1; r >= 0; r--) {
    float[] ring = rings.get(r);
    stroke(ring[4], sat, 100, ring[3]);
    ellipse(ring[0], ring[1], ring[2], ring[2]);
    ring[2] += 7 * u;
    ring[3] -= 70 * max(fade, 0.02);            // rings never linger, or they pile up
    if (ring[3] <= 0) rings.remove(r);
  }

  // the orbs: a soft glow with a bright core
  noStroke();
  for (int i = 0; i < N; i++) {
    float x = shapeX(i);
    float y = shapeY();

    float g = (150 + 170 * pulse[i]) * (0.65 + 0.5 * bright) * u;
    tint(hues[i], sat, 100, 30 + 70 * pulse[i]);
    image(glow, x, y, g, g);

    float s = (30 + 28 * pulse[i]) * u;
    float corner = s / 2 * (1 - blend);          // s/2 = circle, 0 = square
    fill(hues[i], sat * (1 - 0.7 * pulse[i]), 55 + 45 * pulse[i]);   // turns white-hot when played
    rect(x, y, s, s, corner);

    pulse[i] = max(0, pulse[i] - fade);
  }
  noTint();
}

// a wave line through the orbs: its shape is the sound's wave shape (knob),
// it swells with every note and takes the colour of the last one
void drawWave(float sat) {
  float energy = 0;
  for (int i = 0; i < N; i++) energy = max(energy, pulse[i]);
  float amp = (8 + 46 * energy) * u;
  float y0 = shapeY();

  noFill();
  strokeWeight(2 * u);
  stroke(hues[lastNote], sat, 100, 22 + 60 * energy);
  beginShape();
  for (int x = 0; x <= width; x += 4) {
    float phase = x * 0.035 / u - frameCount * 0.06;
    float sine = sin(phase);
    float square = (sine >= 0) ? 1 : -1;
    vertex(x, y0 + amp * lerp(sine, square, blend));
  }
  endShape();
}

void drawNumbers() {
  rectMode(CORNER);
  noStroke();
  fill(232, 70, 5);
  rect(0, height - 34 * u, width, 34 * u);
  fill(0, 0, 70);
  textSize(15 * u);
  String waveName = blend < 0.33 ? "soft" : (blend < 0.66 ? "mixed" : "sharp");
  String text = "shift +" + shift + "   |   filter " + int(cutoff) + " Hz   |   release "
    + nf(release, 1, 1) + " s   |   wave " + waveName + " (" + int(blend * 100) + "%)"
    + "";
  if (useMouse) text += "   |   TEST MODE";
  text(text, 16 * u, height - 12 * u);
  rectMode(CENTER);
}

void keyPressed() {
  if (key == 'h') showNumbers = !showNumbers;
  if (key == 'p') saveFrame("screenshots/shot-####.png");

  int k = "asdf".indexOf(key);
  if (key != CODED && k >= 0) keyBtn[k] = true;

  // test mode only: arrow keys stand in for the hand and the knob
  if (useMouse && key == CODED) {
    float stepMm = (FAR - NEAR) / MAX_SHIFT;
    if (keyCode == UP)    distRaw = constrain(min(distRaw, FAR) - stepMm, NEAR, 2000);
    if (keyCode == DOWN)  distRaw = (distRaw + stepMm >= FAR) ? 2000 : distRaw + stepMm;
    if (keyCode == RIGHT) knobRaw = constrain(knobRaw + 400, 0, 4095);
    if (keyCode == LEFT)  knobRaw = constrain(knobRaw - 400, 0, 4095);
  }
}

void keyReleased() {
  int k = "asdf".indexOf(key);
  if (key != CODED && k >= 0) keyBtn[k] = false;
}
