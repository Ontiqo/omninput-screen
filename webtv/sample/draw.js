// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The sample computer's screens (../app/sample.js): draw(ctx, clip, t) paints one at 1920 x 1080, t from 0 to 1 round
// its loop (everything that moves comes back to where it began). make.py turns them into sample.bin.
"use strict";

const TAU = Math.PI * 2, FONT = '"Segoe UI", "Noto Sans", system-ui, sans-serif';
const APPS = ["Photos", "Music", "Film", "Slides"];
const TINTS = [["#2ee0a4", "#1677c9"], ["#ff8a5c", "#d13f8a"], ["#8f7bff", "#3a4bd8"], ["#ffc65c", "#ef6b3a"]];

function round(c, x, y, w, h, r) {
  c.beginPath(); c.moveTo(x + r, y); c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r);
  c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath();
}
function text(c, s, x, y, size, color, weight, align) {
  c.font = (weight || 400) + " " + size + "px " + FONT; c.fillStyle = color; c.textAlign = align || "left"; c.fillText(s, x, y);
}
function tint(c, i, x, y, w, h) {
  const g = c.createLinearGradient(x, y, x + w, y + h); g.addColorStop(0, TINTS[i][0]); g.addColorStop(1, TINTS[i][1]); return g;
}

function icon(c, i, x, y, s) {
  c.save(); c.translate(x, y); c.scale(s / 100, s / 100);
  c.fillStyle = tint(c, i, 0, 0, 100, 100); round(c, 0, 0, 100, 100, 24); c.fill();
  c.fillStyle = "#fff";
  if (i === 0) { c.beginPath(); c.arc(68, 32, 9, 0, TAU); c.fill(); c.beginPath(); c.moveTo(16, 76); c.lineTo(40, 42); c.lineTo(56, 62); c.lineTo(66, 51); c.lineTo(84, 76); c.fill(); }
  if (i === 1) { c.fillRect(42, 26, 7, 44); c.fillRect(69, 22, 7, 42); c.beginPath(); c.moveTo(42, 26); c.lineTo(76, 19); c.lineTo(76, 31); c.lineTo(42, 38); c.fill(); for (const [a, b] of [[37, 71], [64, 65]]) { c.beginPath(); c.arc(a, b, 11, 0, TAU); c.fill(); } }
  if (i === 2) { c.beginPath(); c.moveTo(36, 26); c.lineTo(76, 50); c.lineTo(36, 74); c.fill(); }
  if (i === 3) { c.fillRect(22, 54, 13, 22); c.fillRect(43, 38, 13, 38); c.fillRect(64, 24, 13, 52); }
  c.restore();
}

function wallpaper(c, t) {
  c.fillStyle = "#0b1620"; c.fillRect(0, 0, 1920, 1080);
  for (const [x, y, r, col, p] of [[420, 260, 760, "46,224,164", 0], [1500, 820, 820, "40,110,220", .5]]) {
    const cx = x + 40 * Math.sin(TAU * (t + p)), cy = y + 26 * Math.cos(TAU * (t + p));
    const g = c.createRadialGradient(cx, cy, 0, cx, cy, r); g.addColorStop(0, "rgba(" + col + ",.34)"); g.addColorStop(1, "rgba(" + col + ",0)");
    c.fillStyle = g; c.fillRect(0, 0, 1920, 1080);
  }
}
function keys(c, back) {
  round(c, 560, 976, 800, 64, 32); c.fillStyle = "rgba(5,10,15,.62)"; c.fill();
  text(c, back ? "Back closes this" : "Arrows move  ·  OK opens  ·  Back ends the sample", 960, 1018, 28, "#e8eef3", 400, "center");
}

function desktop(c, chosen) {
  text(c, "Sample computer", 960, 150, 56, "#fff", 600, "center");
  text(c, "This is what a computer looks like on this TV.", 960, 206, 30, "#b8c6d1", 400, "center");
  APPS.forEach((name, i) => {
    const x = 500 + (i % 2) * 480, y = 280 + (i >> 1) * 330;
    round(c, x, y, 440, 290, 28); c.fillStyle = i === chosen ? "rgba(46,224,164,.16)" : "rgba(255,255,255,.07)"; c.fill();
    c.lineWidth = i === chosen ? 6 : 2; c.strokeStyle = i === chosen ? "#2ee0a4" : "rgba(255,255,255,.14)"; c.stroke();
    icon(c, i, x + 150, y + 44, 140);
    text(c, name, x + 220, y + 246, 36, "#fff", 500, "center");
  });
}

function hills(c, x, y, w, h, t, hue) {
  c.save(); c.beginPath(); c.rect(x, y, w, h); c.clip(); c.translate(x, y);
  const g = c.createLinearGradient(0, 0, 0, h); g.addColorStop(0, "hsl(" + hue + ",60%,38%)"); g.addColorStop(1, "hsl(" + (hue + 40) + ",80%,74%)");
  c.fillStyle = g; c.fillRect(0, 0, w, h);
  c.fillStyle = "rgba(255,244,214,.95)"; c.beginPath(); c.arc(w * .7, h * .32, h * .08, 0, TAU); c.fill();
  for (let k = 0; k < 4; k++) {
    c.fillStyle = "hsl(" + (hue - 20 + k * 6) + ",38%," + (40 - k * 9) + "%)"; c.beginPath(); c.moveTo(0, h);
    for (let i = 0; i <= w; i += 8) c.lineTo(i, h * (.5 + k * .12) + h * .07 * Math.sin(TAU * (i / w * (1 + k) + k * .3 + (k === 3 ? t : 0))) + h * .03 * Math.sin(TAU * i / w * (5 + k)));
    c.lineTo(w, h); c.fill();
  }
  c.restore();
}

function open(c, i, t) {
  const x = 230, y = 80, w = 1460, h = 860;
  c.save(); c.shadowColor = "rgba(0,0,0,.55)"; c.shadowBlur = 60; c.shadowOffsetY = 20; round(c, x, y, w, h, 22); c.fillStyle = "#111b24"; c.fill(); c.restore();
  c.save(); round(c, x, y, w, h, 22); c.clip();
  c.fillStyle = "#1a2732"; c.fillRect(x, y, w, 68); icon(c, i, x + 20, y + 14, 40); text(c, APPS[i], x + 76, y + 45, 28, "#fff", 500);
  const bx = x, by = y + 68, bh = h - 68;
  if (i === 0) {
    hills(c, bx + 40, by + 40, 1000, 712, t, 190);
    [20, 120, 260].forEach((hue, k) => hills(c, bx + 1076, by + 40 + k * 244, 344, 224, t, hue));
  } else if (i === 1) {
    c.fillStyle = tint(c, 1, bx + 80, by + 100, 480, 480); round(c, bx + 80, by + 100, 480, 480, 24); c.fill();
    c.save(); c.translate(bx + 320, by + 340); c.rotate(TAU * t); c.strokeStyle = "rgba(255,255,255,.5)"; c.lineWidth = 10;
    for (let r = 60; r < 200; r += 44) { c.beginPath(); c.arc(0, 0, r, 0, TAU * .8); c.stroke(); } c.restore();
    text(c, "Morning walk", bx + 640, by + 190, 60, "#fff", 600); text(c, "Sample music", bx + 640, by + 240, 32, "#b8c6d1");
    for (let k = 0; k < 24; k++) {
      const v = 60 + 90 * (1 + Math.sin(TAU * (t * (1 + k % 3) + k * .137))) + 40 * Math.sin(TAU * k / 24);
      c.fillStyle = tint(c, 1, 0, by + 300, 0, 300); round(c, bx + 640 + k * 31, by + 580 - v, 20, v, 8); c.fill();
    }
    c.fillStyle = "rgba(255,255,255,.16)"; round(c, bx + 80, by + 670, 1300, 10, 5); c.fill();
    c.fillStyle = "#ff8a5c"; round(c, bx + 80, by + 670, 520, 10, 5); c.fill(); c.beginPath(); c.arc(bx + 600, by + 675, 15, 0, TAU); c.fill();
  } else if (i === 2) {
    const g = c.createLinearGradient(0, by, 0, by + bh); g.addColorStop(0, "#23204f"); g.addColorStop(.55, "#ef7f5a"); g.addColorStop(.56, "#31406f"); g.addColorStop(1, "#0d1830");
    c.fillStyle = g; c.fillRect(bx, by, w, bh);
    c.fillStyle = "#ffe0a8"; c.beginPath(); c.arc(bx + 980, by + bh * .55, 90, Math.PI, 0); c.fill();
    for (let k = 0; k < 9; k++) { c.fillStyle = "rgba(255,214,160," + (.32 - k * .025) + ")"; const ww = 170 - k * 8 + 34 * Math.sin(TAU * (t * 2 + k * .21)); c.fillRect(bx + 980 - ww / 2, by + bh * .58 + k * 30, ww, 9); }
    c.save(); c.translate(bx + 470 + 60 * Math.sin(TAU * t), by + bh * .64 + 8 * Math.sin(TAU * t * 2)); c.rotate(.04 * Math.sin(TAU * t));
    c.fillStyle = "#0b1226"; c.beginPath(); c.moveTo(-130, 0); c.lineTo(130, 0); c.lineTo(90, 46); c.lineTo(-90, 46); c.fill(); c.fillRect(-4, -210, 8, 210);
    c.fillStyle = "#f3e9da"; c.beginPath(); c.moveTo(10, -204); c.lineTo(10, -18); c.lineTo(116, -18); c.fill(); c.beginPath(); c.moveTo(-10, -170); c.lineTo(-10, -18); c.lineTo(-90, -18); c.fill(); c.restore();
  } else {
    c.fillStyle = "#f6f8fa"; round(c, bx + 90, by + 40, 1280, 712, 12); c.fill();
    text(c, "The year so far", bx + 160, by + 140, 58, "#14202b", 600); text(c, "Visitors each month", bx + 160, by + 188, 30, "#5b6b78");
    [.32, .41, .38, .55, .62, .58, .74, .81, .78, .9].forEach((v, k) => {
      const hh = 400 * v * (1 + .05 * Math.sin(TAU * (t + k * .1))); c.fillStyle = tint(c, 3, 0, by + 280, 0, 400); round(c, bx + 170 + k * 114, by + 690 - hh, 74, hh, 10); c.fill();
    });
    c.fillStyle = "#c6d0d8"; c.fillRect(bx + 150, by + 692, 1160, 4);
  }
  c.restore();
}

function draw(c, clip, t) {
  wallpaper(c, t);
  if (clip < 4) desktop(c, clip); else open(c, clip - 4, t);
  keys(c, clip >= 4);
}
