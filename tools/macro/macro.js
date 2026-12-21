// GBA Plus macro converter: readable text -> macro.bin (see macro_player.sv).
//
// One step per line (';' also ends a step):
//   A B L R      the GBA buttons of that name
//   S  E         Start, sElect
//   ^  V  <  >   D-pad up, down, left, right
//   number       frames to wait after the step, 0..4095 (60 = 1 s)
//   ?number      random wait of 0..number frames, number up to 255
//                (an even spread needs 2^n-1: 15, 31, 63, 127, 255)
//   *            hold the buttons for "number" frames instead of tapping
//   # ...        comment to the end of the line
// Spaces, '+' and ',' are ignored; letters can be lower case.
"use strict";

const BUTTONS = { A: 0, B: 1, E: 2, S: 3, ">": 4, "<": 5, "^": 6, V: 7, R: 8, L: 9 };
const MAX_STEPS = 255; // 256 words in the core, one is the end mark

function macroToWords(text) {
  const steps = [];
  const errors = [];
  const lines = text.replace(/\r/g, "").split("\n");
  lines.forEach((line, li) => {
    const code = line.split("#")[0];
    code.split(";").forEach((part) => {
      let btn = 0, num = null, hold = false, rnd = false, bad = null;
      const re = /\s*(\d+|\?|\*|[A-Za-z^<>]|[+,]|\S)/y;
      let m;
      while ((m = re.exec(part)) !== null) {
        const t = m[1];
        if (/^\d+$/.test(t)) {
          if (num !== null) bad = "two numbers in one step";
          num = parseInt(t, 10);
        } else if (t === "?") rnd = true;
        else if (t === "*") hold = true;
        else if (t === "+" || t === ",") { /* separator */ }
        else if (BUTTONS[t.toUpperCase()] !== undefined) btn |= 1 << BUTTONS[t.toUpperCase()];
        else bad = `unknown character "${t}"`;
      }
      if (bad) { errors.push(`line ${li + 1}: ${bad}`); return; }
      if (btn === 0 && num === null && !rnd && !hold) return; // empty
      if (num === null) num = 0;
      if (num > 4095) { errors.push(`line ${li + 1}: ${num} frames is more than 4095`); return; }
      if (rnd && num > 255) { errors.push(`line ${li + 1}: random wait ?${num} is more than 255`); return; }
      if (hold && btn === 0) { errors.push(`line ${li + 1}: * needs at least one button`); return; }
      if (btn === 0 && num === 0) return; // waits 0 frames: nothing to do
      steps.push((btn | (num << 10) | (hold ? 1 << 22 : 0) | (rnd ? 1 << 23 : 0)) >>> 0);
    });
  });
  if (steps.length > MAX_STEPS) errors.push(`${steps.length} steps, at most ${MAX_STEPS} fit`);
  return { steps, errors };
}

// Little-endian words plus the end mark (a zero word).
function wordsToBytes(steps) {
  const out = new Uint8Array((steps.length + 1) * 4);
  const dv = new DataView(out.buffer);
  steps.forEach((w, i) => dv.setUint32(i * 4, w, true));
  return out;
}

// Frames of one run, for the page's summary (random waits counted at their maximum).
function macroFrames(steps, hold = 4) {
  let f = 0;
  for (const w of steps) {
    const btn = w & 0x3ff, num = (w >>> 10) & 0xfff, isHold = (w >>> 22) & 1;
    if (btn === 0) f += num;
    else if (isHold) f += Math.max(num, 1) + 1;
    else f += hold + num + 1;
  }
  return f;
}

if (typeof module !== "undefined") module.exports = { macroToWords, wordsToBytes, macroFrames };
