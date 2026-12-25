# Lullacast's look

"Door ajar": you leave the door ajar so that you can hear them. The light makes an L.

| File | What |
|---|---|
| `icon.svg` | The drawing: a background, a foreground and a single-colour layer |
| `palette.json` | The baby and pet colours |
| `export.js` | Writes every Android and iPhone icon, the launch screens, and the colours in `packages/profiles` |
| `check.js` | Measures contrast (WCAG AA) and how far the alarm stays from other colours under colour blindness |
| `pictures/` | How it looks on the real screens |

Change `icon.svg` or `palette.json`, never the exported files. Then, with Node and [Playwright](https://playwright.dev)
(`npm install -g playwright`):

    node design/check.js
    node design/export.js

## Rules

- The alarm colour is for the alarm only. It differs from the calm banner in lightness, not only in hue, so it stands out without
  colour vision.
- The launch screen uses the baby background and a dimmed drawing, whatever the phone's own theme.

## How the pictures were made

The real start and monitor screens ran as a Linux build in a throwaway copy, with a stand-in for `CaregiverSession` that sets each
state by hand. The colour blindness picture uses the matrices of Machado, Oliveira and Fernandes (2009) at full severity.
