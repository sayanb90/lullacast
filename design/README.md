# Lullacast's look

| File | What |
|---|---|
| `icons/*.svg` | One drawing per direction, with a background, a foreground and a single-colour layer |
| `palettes.json` | The baby and pet colours of each direction |
| `export.js` | Applies one direction: every Android and iPhone icon, the launch screens, and the colours in `packages/profiles` |
| `check.js` | Measures contrast (WCAG AA) and how far the alarm stays from other colours under colour blindness |
| `pictures/` | The three directions on the real screens |

Direction A, "Door ajar", is applied. To try another, with Node and [Playwright](https://playwright.dev) (`npm install -g playwright`):

    node design/check.js
    node design/export.js string     # or basket, or ajar

Then run the app. Change the drawing or `palettes.json`, never the exported files.

## The directions

- **A. Door ajar** (recommended). You leave the door ajar so that you can hear them. The light makes an L.
- **B. Two cups and a string.** Two phones joined directly, with nothing in between.
- **C. Basket.** Someone small, held. It could be a cot or a pet's bed.

## Rules

- The alarm colour is for the alarm only. It differs from the calm banner in lightness, not only in hue, so it stands out without
  colour vision.
- The launch screen uses the baby background and a dimmed drawing, whatever the phone's own theme.

## How the pictures were made

The real start and monitor screens ran as a Linux build in a throwaway copy, with a stand-in for `CaregiverSession` that sets each
state by hand. The colour blindness picture uses the matrices of Machado, Oliveira and Fernandes (2009) at full severity.
