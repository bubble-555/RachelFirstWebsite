// =============================================================
//  Breath + distance instrument
//    distance (laser) -> sound: closer = louder and higher, far away = silent
//    breath   (CO2)   -> picture: thermal-camera blocks, cold blue -> hot yellow
//
//  ESP32 sends lines like:  412,350   (co2 ppm, distance mm)
//
//  Keys:  b  re-measure the CO2 baseline (do this when you get to the classroom!)
//         d  show / hide the numbers
//         s  save a screenshot into /screenshots
//
//  No ESP32 connected? Mouse mode: mouse X = distance, mouse Y = breath
// =============================================================

import processing.serial.*;
import processing.sound.*;

// ---------- settings to tune ----------
int PORT_INDEX = 2;        // same as last class - check the list in the console
float CO2_RANGE = 300;     // how many ppm above the baseline = fully hot
float NEAR = 50;           // mm - closest distance (loudest, highest)
float FAR  = 800;          // mm - farther than this = silent
float LOW_HZ  = 220;       // pitch when far
float HIGH_HZ = 880;       // pitch when close
int BW = 46, BH = 31;      // coarse grid of heat values, smoothly blended in between
float[][] grid = new float[BW][BH];
color[] lut = new color[256];   // ready-made thermal colours, 0 = cold ... 255 = hot
PImage img;

Serial port;
boolean useMouse = false;
SinOsc osc;

// raw values from the ESP32
float co2Raw = 0;
float distRaw = 2000;

// baseline = normal CO2 level of the room, measured during the first 3 seconds
float baseline = -1;
float baseSum = 0;
int baseCount = 0;
int baseStart;

// smoothed values
float heat = 0;    // 0 = cold, 1 = hot
float vol = 0;
float freq = 220;
float shake = 0;   // 0 = calm, 1 = someone is very close
float flow = 0;    // how far the colour blobs have drifted

boolean showDebug = true;
color[] pal;

void setup() {
  size(900, 600);
  noStroke();
  img = createImage(width, height, RGB);

  // thermal-camera colours: dark blue -> purple -> red -> orange -> yellow
  pal = new color[] {
    color(10, 10, 60), color(70, 30, 150), color(200, 30, 80),
    color(245, 120, 30), color(255, 240, 110)
  };
  for (int i = 0; i < 256; i++) lut[i] = thermal(i / 255.0);

  String[] ports = Serial.list();
  printArray(ports);
  if (PORT_INDEX < ports.length) {
    try {
      port = new Serial(this, ports[PORT_INDEX], 115200);
      port.bufferUntil('\n');
    } catch (Exception e) {
      useMouse = true;
    }
  } else {
    useMouse = true;
  }
  if (useMouse) {
    println("No ESP32 -> mouse mode (X = distance, Y = breath)");
    baseline = 400;
  }

  osc = new SinOsc(this);
  osc.play();
  osc.amp(0);

  baseStart = millis();
}

void serialEvent(Serial p) {
  String line = p.readStringUntil('\n');
  if (line == null) return;
  String[] v = split(trim(line), ',');
  if (v.length != 2) return;       // ignore messages like "# VL53L0X not found"
  float a = float(v[0]);
  float b = float(v[1]);
  if (Float.isNaN(a) || Float.isNaN(b)) return;
  co2Raw = a;
  distRaw = b;
}

void draw() {
  if (useMouse) {
    distRaw = map(mouseX, 0, width, NEAR, FAR + 200);
    co2Raw  = map(mouseY, height, 0, 400, 400 + CO2_RANGE);
  }

  // ---- baseline: average CO2 of the first 3 seconds ----
  if (baseline < 0) {
    if (co2Raw > 0) {
      baseSum += co2Raw;
      baseCount++;
    }
    if (millis() - baseStart > 3000 && baseCount > 0) {
      baseline = baseSum / baseCount;
      println("CO2 baseline = " + baseline);
    }
  }

  // ---- breath -> heat (heats up faster than it cools down) ----
  float target = 0;
  if (baseline > 0) target = constrain((co2Raw - baseline) / CO2_RANGE, 0, 1);
  heat = lerp(heat, target, target > heat ? 0.08 : 0.06);   // last number = cooling speed

  // ---- distance -> volume and pitch ----
  float d = constrain(distRaw, NEAR, FAR);
  float targetVol  = (distRaw >= FAR) ? 0 : map(d, NEAR, FAR, 0.8, 0);
  float targetFreq = map(d, NEAR, FAR, HIGH_HZ, LOW_HZ);
  vol  = lerp(vol, targetVol, 0.15);
  freq = lerp(freq, targetFreq, 0.2);
  osc.amp(vol);
  osc.freq(freq);

  // ---- distance -> shaking picture: the closer you get, the more it trembles ----
  float close = (distRaw >= FAR) ? 0 : map(d, NEAR, FAR, 1, 0);
  shake = lerp(shake, close, 0.15);
  flow += 0.005 + shake * 0.04;   // blobs also drift faster, like it's nervous

  drawThermal();
  if (showDebug) drawDebug();
}

// smooth "thermal camera" picture; breath makes a hot spot grow from the middle
void drawThermal() {
  float t = flow;

  // 1. heat value at each point of a coarse grid
  float maxD = dist(0, 0, (BW-1)/2.0, (BH-1)/2.0);
  for (int gy = 0; gy < BH; gy++) {
    for (int gx = 0; gx < BW; gx++) {
      float n = noise(gx * 0.12, gy * 0.12, t);                          // slow drifting blobs
      float centre = 1 - dist(gx, gy, (BW-1)/2.0, (BH-1)/2.0) / maxD;    // 1 in the middle
      grid[gx][gy] = n * 0.45 + heat * (0.3 + centre * 0.9);
    }
  }

  // 2. every screen pixel blends the 4 nearest grid points -> soft gradients, no blocks
  img.loadPixels();
  float sx = (BW - 1) / float(width);
  float sy = (BH - 1) / float(height);
  for (int y = 0; y < height; y++) {
    float fy = y * sy;
    int y0 = int(fy);
    float ty = fy - y0;
    for (int x = 0; x < width; x++) {
      float fx = x * sx;
      int x0 = int(fx);
      float tx = fx - x0;
      float top = grid[x0][y0]     + (grid[x0+1][y0]     - grid[x0][y0])     * tx;
      float bot = grid[x0][y0+1]   + (grid[x0+1][y0+1]   - grid[x0][y0+1])   * tx;
      float h = top + (bot - top) * ty;
      img.pixels[y * width + x] = lut[constrain(int(h * 255), 0, 255)];
    }
  }
  img.updatePixels();

  // shake: draw the picture a bit bigger than the window and jiggle it,
  // so no empty edges show. shake*shake = barely moves when far, strong when very close
  float amp = shake * shake * 18;
  float dx = random(-amp, amp);
  float dy = random(-amp, amp);
  image(img, -20 + dx, -20 + dy, width + 40, height + 40);
}

// 0..1 -> colour along the thermal palette
color thermal(float v) {
  float p = v * (pal.length - 1);
  int i = min(floor(p), pal.length - 2);
  return lerpColor(pal[i], pal[i + 1], p - i);
}

void drawDebug() {
  fill(0, 150);
  rect(10, 10, 260, 110, 6);
  fill(255);
  textSize(12);
  textAlign(LEFT, TOP);
  String b = baseline < 0 ? "measuring..." : nf(baseline, 0, 0);
  text("CO2: " + nf(co2Raw, 0, 0) + "   baseline: " + b, 20, 20);
  text("heat: " + nf(heat, 0, 2), 20, 40);
  text("distance: " + nf(distRaw, 0, 0) + " mm", 20, 60);
  text("pitch: " + nf(freq, 0, 0) + " Hz   volume: " + nf(vol, 0, 2), 20, 80);
  text(useMouse ? "MOUSE MODE" : "ESP32", 20, 100);
}

void keyPressed() {
  if (key == 'b') {           // re-measure the room's CO2 level
    baseline = -1;
    baseSum = 0;
    baseCount = 0;
    baseStart = millis();
  }
  if (key == 'd') showDebug = !showDebug;
  if (key == 's') saveFrame("screenshots/shot-####.png");
}
