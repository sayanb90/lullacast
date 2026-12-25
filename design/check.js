// Prints every contrast the app relies on, and how far the alarm stays from
// the other colours under each kind of colour blindness. Fails below the limit.
const palettes = require('./palettes.json');

const channels = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
const linear = (hex) => channels(hex).map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
const luminance = (hex) => linear(hex).reduce((sum, c, i) => sum + c * [0.2126, 0.7152, 0.0722][i], 0);
const contrast = (a, b) => {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
};

// Machado, Oliveira and Fernandes (2009), severity 1.0, on linear RGB.
const vision = {
  usual: [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
  protanopia: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]],
  deuteranopia: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.01182, 0.04294, 0.968881]],
  tritanopia: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.3039]],
};
const dot = (rows, v) => rows.map((r) => r.reduce((s, k, i) => s + k * v[i], 0));
const lab = (hex, sight) => {
  const rgb = dot(vision[sight], linear(hex)).map((c) => Math.min(1, Math.max(0, c)));
  const [x, y, z] = dot([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]], rgb)
    .map((c, i) => c / [0.9505, 1, 1.089][i])
    .map((t) => (t > 216 / 24389 ? Math.cbrt(t) : (24389 / 27 * t + 16) / 116));
  return [116 * y - 16, 500 * (x - y), 200 * (y - z)];
};
const distance = (a, b, sight) => Math.hypot(...lab(a, sight).map((v, i) => v - lab(b, sight)[i]));

// WCAG AA: 4.5 for text (1.4.3), 3 for the shape of a control (1.4.11).
const pairs = [
  ['Listening and unsteady banner', 'text', 'banner', 4.5],
  ['Page text', 'text', 'background', 4.5],
  ['Hold to talk, label', 'onControl', 'control', 4.5],
  ['Hold to talk, shape', 'control', 'background', 3],
  ['Text buttons on the page', 'control', 'background', 4.5],
  ['Text buttons in a dialog', 'control', 'banner', 4.5],
  ['Talking, label', 'onTalking', 'talking', 4.5],
  ['Talking, shape', 'talking', 'background', 3],
  ['Quiet buttons', 'onQuiet', 'quiet', 4.5],
  ['Outlines', 'outline', 'background', 3],
  ['Alarm, words and Silence', 'onAlarm', 'alarm', 4.5],
  ['Alarm against the page', 'alarm', 'background', 3],
  ['Alarm against the calm banner', 'alarm', 'banner', 3],
  ['Battery warning', 'onWarning', 'warning', 4.5],
];
// Not a WCAG rule: ours. About 10 is plainly different side by side.
const FAR_ENOUGH = 20;

let failed = false;
const mark = (ok) => { if (!ok) failed = true; return ok ? '' : ' FAIL'; };
for (const [id, direction] of Object.entries(palettes)) {
  console.log(`\n## ${direction.name} (${id})\n\n| Contrast | Needs | Baby | Pet |\n|---|---|---|---|`);
  for (const [what, a, b, needs] of pairs) {
    const cell = (m) => { const c = contrast(direction[m][a], direction[m][b]); return (Math.floor(c * 10) / 10).toFixed(1) + mark(c >= needs); };
    console.log(`| ${what} | ${needs} | ${cell('baby')} | ${cell('pet')} |`);
  }
  console.log(`\n| Alarm colour distance (needs ${FAR_ENOUGH}) | ${Object.keys(vision).join(' | ')} |\n|---|---|---|---|---|`);
  for (const mode of ['baby', 'pet']) for (const other of ['banner', 'control', 'talking', 'warning']) {
    const cells = Object.keys(vision).map((s) => { const d = distance(direction[mode].alarm, direction[mode][other], s); return Math.floor(d) + mark(d >= FAR_ENOUGH); });
    console.log(`| ${mode}: alarm and ${other} | ${cells.join(' | ')} |`);
  }
}
process.exitCode = failed ? 1 : 0;
