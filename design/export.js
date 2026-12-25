// From icon.svg and palette.json, writes every icon and launch picture for
// Android and iPhone, and the colours in packages/profiles.
// Drawings may use only <path> with a plain fill, so that Android's vector
// format can hold exactly the same shapes.
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const palette = require('./palette.json');

const root = path.join(__dirname, '..');
const res = path.join(root, 'apps/mobile/android/app/src/main/res');
const runner = path.join(root, 'apps/mobile/ios/Runner');
const write = (file, data) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
};

const drawing = fs.readFileSync(path.join(__dirname, 'icon.svg'), 'utf8');
const layer = (id) => {
  const body = drawing.match(new RegExp(`<g id="${id}">([\\s\\S]*?)</g>`))[1];
  return [...body.matchAll(/<path fill="(#\w{6})" d="([^"]+)"\/>/g)].map(([, fill, d]) => ({ fill, d }));
};
const background = layer('background');
const foreground = layer('foreground');
const monochrome = layer('monochrome');

// Android may cut an icon to any shape that keeps a circle 66 units wide.
for (const { d } of [...foreground, ...monochrome]) {
  let [x, y] = [0, 0];
  for (const [, command, numbers] of d.matchAll(/([A-Z])([-\d.,]*)/g)) {
    const [a, b] = numbers.split(',').map(Number);
    if (command === 'M' || command === 'L') [x, y] = [a, b];
    else if (command === 'H') x = a;
    else if (command === 'V') y = a;
    else if (command !== 'Z') throw new Error(`Draw with M, L, H, V and Z only: ${d}`);
    if (Math.hypot(x - 54, y - 54) > 33) throw new Error(`${x},${y} is outside the safe zone`);
  }
}

const night = palette.baby.background;

// The launch drawing is dimmed, because it may light up a dark room.
const mix = (a, b, share) =>
  '#' + [1, 3, 5].map((i) => Math.round(parseInt(a.slice(i, i + 2), 16) * share + parseInt(b.slice(i, i + 2), 16) * (1 - share))
    .toString(16).padStart(2, '0')).join('').toUpperCase();
const dimmed = foreground.map(({ fill, d }) => ({ fill: mix(fill, night, 0.55), d }));

// ---- Android

const note = '<!-- Written by design/export.js. Change the drawing there. -->';
const vector = (paths, { dp = 108, view = 108 } = {}) => {
  const shift = (108 - view) / 2;
  const shapes = paths.map(({ fill, d }) => `<path android:fillColor="${fill}" android:pathData="${d}"/>`);
  const body = shift
    ? [`<group android:translateX="${-shift}" android:translateY="${-shift}">`, ...shapes.map((s) => `    ${s}`), '</group>']
    : shapes;
  return `<?xml version="1.0" encoding="utf-8"?>
${note}
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="${dp}dp"
    android:height="${dp}dp"
    android:viewportWidth="${view}"
    android:viewportHeight="${view}">
${body.map((line) => `    ${line}`).join('\n')}
</vector>
`;
};
write(path.join(res, 'drawable/ic_launcher_foreground.xml'), vector(foreground));
write(path.join(res, 'drawable/ic_launcher_monochrome.xml'), vector(monochrome));
write(path.join(res, 'drawable/launch_mark.xml'), vector(dimmed, { dp: 288 }));
write(path.join(res, 'drawable/ic_listening.xml'), vector(monochrome, { dp: 24, view: 50 }));
write(path.join(res, 'values/colors.xml'), `<?xml version="1.0" encoding="utf-8"?>
${note}
<resources>
    <color name="ic_launcher_background">${background[0].fill}</color>
    <color name="launch_background">${night}</color>
</resources>
`);

// ---- iPhone launch screen

const storyboard = path.join(runner, 'Base.lproj/LaunchScreen.storyboard');
const [r, g, b] = [1, 3, 5].map((i) => (parseInt(night.slice(i, i + 2), 16) / 255).toFixed(4));
write(storyboard, fs.readFileSync(storyboard, 'utf8')
  .replace(/(<color key="backgroundColor") red="[^"]*" green="[^"]*" blue="[^"]*"/, `$1 red="${r}" green="${g}" blue="${b}"`)
  .replace(/(<image name="LaunchImage") width="[^"]*" height="[^"]*"/, '$1 width="192" height="192"'));

// ---- Colours

const profiles = path.join(root, 'packages/profiles/lib/src/subject_profile.dart');
let dart = fs.readFileSync(profiles, 'utf8');
for (const mode of ['baby', 'pet']) {
  dart = dart.replace(new RegExp(`const ${mode}Profile = [\\s\\S]*?\\n\\);`), (block) => {
    for (const [name, hex] of Object.entries(palette[mode])) {
      const line = new RegExp(`(\\b${name}: 0xFF)\\w{6}`);
      if (!line.test(block)) throw new Error(`${mode}Profile has no ${name}`);
      block = block.replace(line, `$1${hex.slice(1)}`);
    }
    return block;
  });
}
write(profiles, dart);

// ---- Pictures

const svg = (paths, view, corner = 0) => {
  const from = (108 - view) / 2;
  const shapes = paths.map(({ fill, d }) => `<path fill="${fill}" d="${d}"/>`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${from} ${from} ${view} ${view}" style="display:block;width:100vw;border-radius:${corner}%">${shapes}</svg>`;
};
const icon = [...background, ...foreground];

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const picture = async (file, px, markup, transparent) => {
    await page.setViewportSize({ width: px, height: px });
    await page.setContent(`<body style="margin:0">${markup}</body>`);
    write(file, await page.screenshot({ omitBackground: transparent }));
  };

  // Android 7 and older, which have no adaptive icons.
  for (const [density, scale] of Object.entries({ mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 })) {
    await picture(path.join(res, `mipmap-${density}/ic_launcher.png`), 48 * scale, svg(icon, 64, 22), true);
  }
  // Apple cuts the corners itself and refuses transparency.
  const set = path.join(runner, 'Assets.xcassets/AppIcon.appiconset');
  for (const { size, scale, filename } of JSON.parse(fs.readFileSync(path.join(set, 'Contents.json'), 'utf8')).images) {
    await picture(path.join(set, filename), Math.round(parseFloat(size) * parseInt(scale, 10)), svg(icon, 64), false);
  }
  for (const scale of [1, 2, 3]) {
    const suffix = scale === 1 ? '' : `@${scale}x`;
    await picture(path.join(runner, `Assets.xcassets/LaunchImage.imageset/LaunchImage${suffix}.png`), 192 * scale, svg(dimmed, 72), true);
  }
  await browser.close();
  console.log('Exported.');
})();
