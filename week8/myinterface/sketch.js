// DON'T TOUCH ME! — organic orbit prototype
// Open hand: approach -> touch -> follow the palm for 2s -> slowly split into five liquid figures.
// Fist: startled -> escape -> hide. No hand: wander.

let video;
let handPose;
let hands = [];
let gesture = "No Hand";
let rawGesture = "No Hand";
let sameGestureFrames = 0;
let palmX = 380;
let palmY = 250;

let creatureX = 380;
let creatureY = 265;
let creatureAlpha = 255;
let mode = "WANDER";
let modeStart = 0;
let escapeDirection = 1;
let creatureSize = 52;

let orbitAngle = 0;
let orbitRadius = 72;
const touchDistance = 48;

// Hidden layer where the organic figures are drawn before being melted together.
let gooLayer;
let orbitGrow = 0;       // 0 = round creature, 1 = fully formed figures (eased)
let orbitProgress = 0;   // raw 0-1 timer behind orbitGrow
const followTime = 2000; // ms the creature rides on the palm before it starts to change
const morphTime = 3500;  // ms the change from circle to figures takes

function preload() {
  handPose = ml5.handPose();
}

function setup() {
  let canvas = createCanvas(760, 500);
  canvas.parent("game");

  gooLayer = createGraphics(380, 380);

  video = createCapture(VIDEO);
  video.size(640, 480);
  video.hide();

  creatureX = width / 2;
  creatureY = height * 0.53;

  document.getElementById("status").textContent = "HandPose running";
  handPose.detectStart(video, gotHands);
}

function gotHands(results) {
  hands = results;
}

function draw() {
  background(255);
  updateGesture();
  drawGuideLines();
  updateCreature();
  drawCreature();
  drawWebcamPreview();
  drawLabels();
}

function updateGesture() {
  let detected = "No Hand";

  if (hands.length > 0 && hands[0].keypoints) {
    let k = hands[0].keypoints;
    let wrist = k[0];
    let anchors = [0, 5, 9, 13, 17];
    let x = 0;
    let y = 0;
    for (let i of anchors) {
      x += k[i].x;
      y += k[i].y;
    }

    // Mirror hand position to match the webcam preview.
    palmX = width - (x / anchors.length) * (width / video.width);
    palmY = (y / anchors.length) * (height / video.height);

    let tips = [8, 12, 16, 20];
    let joints = [6, 10, 14, 18];
    let extended = 0;
    for (let i = 0; i < 4; i++) {
      let tipDistance = dist(k[tips[i]].x, k[tips[i]].y, wrist.x, wrist.y);
      let jointDistance = dist(k[joints[i]].x, k[joints[i]].y, wrist.x, wrist.y);
      if (tipDistance > jointDistance * 1.13) extended++;
    }

    if (extended >= 3) detected = "Open Hand";
    else if (extended <= 1) detected = "Fist";
    else detected = "Unclear";
  }

  // Smooth accidental one-frame classification changes.
  if (detected === rawGesture) sameGestureFrames++;
  else {
    rawGesture = detected;
    sameGestureFrames = 0;
  }
  if (sameGestureFrames > 4) gesture = detected;
}

function updateCreature() {
  if (gesture === "Fist" &&
      mode !== "STARTLED" && mode !== "ESCAPE" && mode !== "HIDDEN") {
    mode = "STARTLED";
    modeStart = millis();
    escapeDirection = palmX <= creatureX ? 1 : -1;
  }

  if (mode === "STARTLED") {
    creatureX += random(-2.5, 2.5);
    creatureY += random(-2.5, 2.5);
    if (millis() - modeStart > 350) {
      mode = "ESCAPE";
      modeStart = millis();
    }
  } else if (mode === "ESCAPE") {
    let elapsed = millis() - modeStart;
    let speed = min(25, 9 + elapsed / 65);
    creatureX += escapeDirection * speed;
    creatureY += sin(frameCount * 0.55) * 2;
    if (creatureX < -105 || creatureX > width + 105) {
      mode = "HIDDEN";
      modeStart = millis();
    }
  } else if (mode === "HIDDEN") {
    if (millis() - modeStart > 850 && gesture !== "Fist") {
      creatureX = escapeDirection > 0 ? -45 : width + 45;
      creatureY = height * 0.56;
      creatureAlpha = 0;
      mode = "RETURN";
    }
  } else if (mode === "FOLLOW" && (gesture === "Open Hand" || gesture === "Unclear")) {
    // Still a round creature: it sits on the palm and follows it around.
    creatureAlpha = lerp(creatureAlpha, 255, 0.08);
    creatureX = lerp(creatureX, palmX, 0.18);
    creatureY = lerp(creatureY, palmY, 0.18);
    if (millis() - modeStart > followTime) {
      mode = "ORBIT";
      orbitProgress = 0;
      orbitGrow = 0;
      orbitAngle = -HALF_PI;
    }
  } else if (mode === "ORBIT" && gesture === "Open Hand") {
    // Slowly change from circle to figures (smooth start and end).
    orbitProgress = min(1, orbitProgress + deltaTime / morphTime);
    orbitGrow = orbitProgress * orbitProgress * (3 - 2 * orbitProgress);
    // The ring follows the palm; five figures walk around it as one group.
    orbitAngle += 0.022;   // orbit speed
    // Keep a sensible blob position for when orbiting ends.
    let goalX = palmX + cos(orbitAngle) * orbitRadius;
    let goalY = palmY + sin(orbitAngle) * orbitRadius;
    creatureX = lerp(creatureX, constrain(goalX, 30, width - 30), 0.13);
    creatureY = lerp(creatureY, constrain(goalY, 30, height - 30), 0.13);
  } else {
    creatureAlpha = lerp(creatureAlpha, 255, 0.04);
    let goalX;
    let goalY;

    if (gesture === "Open Hand") {
      mode = "APPROACH";
      goalX = constrain(palmX, 45, width - 45);
      goalY = constrain(palmY, 45, height - 45);
      if (dist(creatureX, creatureY, palmX, palmY) < touchDistance) {
        mode = "FOLLOW";
        modeStart = millis();
      }
    } else {
      mode = "WANDER";
      goalX = width * 0.5 + sin(frameCount * 0.017) * 110;
      goalY = height * 0.52 + cos(frameCount * 0.021) * 60;
    }

    creatureX = lerp(creatureX, goalX, 0.055);
    creatureY = lerp(creatureY, goalY, 0.055);
  }
}

function drawGuideLines() {
  stroke(238);
  strokeWeight(1);
  for (let x = 40; x < width; x += 40) line(x, 0, x, height);
  for (let y = 40; y < height; y += 40) line(0, y, width, y);

  if (hands.length > 0) {
    push();
    noFill();
    stroke(240, 80, 58, 135);
    strokeWeight(1.5);
    if (gesture === "Open Hand") {
      circle(palmX, palmY, 46);
      circle(palmX, palmY, 7);
    } else if (gesture === "Fist") {
      rectMode(CENTER);
      rect(palmX, palmY, 46, 46);
      rect(palmX, palmY, 7, 7);
    }
    pop();
  }
}

function drawCreature() {
  if (mode === "HIDDEN") return;

  // ORBIT: the organic ring is the only thing drawn.
  if (mode === "ORBIT") {
    drawOrbitOrganic(palmX, palmY);
    return;
  }

  // Original tiny round creature (approach, wander, startled, escape).
  push();
  translate(creatureX, creatureY);
  let wobble = mode === "ESCAPE" ? 0.8 : 1 + sin(frameCount * 0.1) * 0.045;
  scale(wobble, 1 / wobble);
  noStroke();
  fill(15, 15, 15, creatureAlpha);
  ellipse(0, 0, creatureSize, creatureSize);
  fill(255, creatureAlpha);
  if (mode === "STARTLED" || mode === "ESCAPE") {
    ellipse(-9, -5, 7, 11);
    ellipse(9, -5, 7, 11);
    ellipse(0, 10, 7, 9);
  } else {
    circle(-9, -4, 5);
    circle(9, -4, 5);
  }
  pop();
}

// ---------- ORGANIC ORBIT (side view) ----------
// The figures stand upright on a tilted ring and are seen from the side.
// Near figures are bigger and lower, far figures smaller and higher.
// Each body is built from soft dots; a blur + contrast pass melts them together.

const ORBIT_R = 88;       // ring size
const ORBIT_TILT = 0.38;  // 0.2 = almost side-on, 0.6 = looking down from above

// Turn "angle on the ring + height above the floor" into a screen position.
function ringPoint(a, h) {
  let s = map(sin(a), -1, 1, 0.66, 1.16);   // depth: far = small, near = big
  return {
    x: cos(a) * ORBIT_R * orbitGrow,
    y: sin(a) * ORBIT_R * ORBIT_TILT * orbitGrow - h * s * orbitGrow,
    s: s * orbitGrow
  };
}

// one soft dot, drifting slightly so the shape never holds still
function gooDot(g, a, h, size, seed, t) {
  let p = ringPoint(a, h);
  let wx = (noise(seed, t) - 0.5) * 7 * p.s;
  let wy = (noise(seed + 50, t) - 0.5) * 7 * p.s;
  g.circle(p.x + wx, p.y + wy, size * 2 * p.s);
}

function drawOrbitOrganic(cx, cy) {
  let g = gooLayer;
  const count = 5;                 // number of figures
  const step = TWO_PI / count;
  let drop = 28 * orbitGrow;       // ring settles a little below the palm
  let t = frameCount * 0.02;       // speed of the liquid motion

  // faint floor ring, so the eye reads the ground plane
  push();
  noFill();
  stroke(0, 55 * orbitGrow);
  strokeWeight(1.2);
  ellipse(cx, cy + drop, ORBIT_R * 2 * orbitGrow, ORBIT_R * 2 * ORBIT_TILT * orbitGrow);
  pop();

  g.background(255);
  g.noStroke();
  g.fill(0);
  g.push();
  g.translate(g.width / 2, g.height / 2);

  // the original round creature, shrinking on the palm while the figures pull out of it
  let rest = 1 - orbitGrow;
  if (rest > 0.02) g.circle(0, -drop, creatureSize * rest);

  let heads = [];
  for (let i = 0; i < count; i++) {
    let a = orbitAngle + i * step;
    let id = i * 30;
    let walk = t * 3 + i * 1.4;
    let bob = abs(sin(walk)) * 3;          // body bounces with each step
    let lean = 0.05;                       // lean into the walking direction

    // legs: two columns of dots, feet lift alternately
    for (let side of [-1, 1]) {
      let lift = max(0, sin(walk + (side > 0 ? 0 : PI))) * 7;
      let stride = sin(walk + (side > 0 ? 0 : PI)) * 0.07;
      gooDot(g, a + side * 0.12 + stride, lift, 5.5, id + 1 + side, t);
      gooDot(g, a + side * 0.11 + stride * 0.5, 11 + lift * 0.5, 6.5, id + 4 + side, t);
    }

    // hips, belly, chest
    gooDot(g, a + lean * 0.3, 23 + bob, 10.5, id + 7, t);
    gooDot(g, a + lean * 0.6, 37 + bob, 12.5, id + 8, t);
    gooDot(g, a + lean, 50 + bob, 11, id + 9, t);

    // arms reach along the ring toward the neighbours: join, stretch, let go
    let reach = 0.42 + 0.10 * sin(t * 1.7 + i * 2.3);
    for (let side of [-1, 1]) {
      gooDot(g, a + side * step * reach * 0.33, 49 + bob, 8.5, id + 12 + side, t);
      gooDot(g, a + side * step * reach * 0.66, 44 + bob * 0.5, 7.5, id + 15 + side, t);
      gooDot(g, a + side * step * reach, 41, 7, id + 18 + side, t);
    }

    heads.push(ringPoint(a + lean * 1.3, 76 + bob + sin(t * 2 + i) * 1.5));
  }
  g.pop();

  // melt the dots together and paste onto the main canvas
  push();
  blendMode(MULTIPLY);   // white disappears, so the grid stays visible
  drawingContext.filter = "blur(" + (5 * pixelDensity()) + "px) contrast(30)";
  image(g, cx - g.width / 2, cy - g.height / 2 + drop);
  drawingContext.filter = "none";
  blendMode(BLEND);
  pop();

  // heads: separate floating dots above each body
  push();
  noStroke();
  fill(0);
  for (let h of heads) {
    circle(cx + h.x, cy + drop + h.y, 19 * h.s);
  }
  // the creature's eyes fade out as it starts to change
  if (orbitGrow < 0.25) {
    fill(255, 255 * (1 - orbitGrow / 0.25));
    circle(cx - 9, cy - 4, 5);
    circle(cx + 9, cy - 4, 5);
  }
  pop();
}

// ---------- UI ----------

function drawWebcamPreview() {
  if (!video) return;
  let w = 160;
  let h = 120;
  let x = width - w - 20;
  let y = 24;
  push();
  translate(x + w, y);
  scale(-1, 1);
  image(video, 0, 0, w, h);
  pop();
}

function drawLabels() {
  noStroke();
  fill(25);
  textFont("Arial");
  textSize(13);
  text("GESTURE: " + gesture.toUpperCase(), 20, 31);
  textSize(11);
  fill(115);
  text("BEHAVIOR: " + mode, 20, 51);
  text("CAMERA", width - 180, 164);
  text("Open hand = approach / touch = follow, then organic orbit / fist = escape", 20, height - 20);
}