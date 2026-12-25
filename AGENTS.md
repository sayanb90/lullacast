# Working on Lullacast

Read `README.md` for the layout and commands.

## Rules that protect the product

- **A dead Station must never look like a sleeping baby.** Any change to the link, heartbeat or audio path keeps
  `LinkWatchdog` honest: "Listening" is shown only while the microphone is hearing and audio is arriving.
- **A Caregiver's phone never goes quiet without saying so.** Alarms, notices and the ongoing notification go through
  `CaregiverGuard`. Anything that ends monitoring on purpose also clears the "Lullacast has stopped" notice.
- **No media through our server.** Never add a path that sends audio or video to the VPS, and never install a relay on it.
- **Never ask "is this a baby?" in shared code.** Differences belong in a `SubjectProfile`.
- **Messages between phones are versioned by tolerance.** Add optional fields or new message types; never change the meaning of an
  existing one. The other phone may be running an older app.
- **Every connection-setup message is signed** with the pairing secret. Never log a pairing code or secret.
- This repository is public. No prices, credentials or personal data in it.

## Checks before a pull request

The four commands under "Check it" in `README.md`. CI runs the same ones and builds the Android app.

## Agent contract

- Jira: project `SCRUM`, epic `SCRUM-373`, label `lullacast`
- Base branch: `main`. Branch `<type>/SCRUM-<n>-<slug>`, PR title `SCRUM-<n>: <summary>`, draft first; never push to `main`
- Notion Runbook: https://app.notion.com/p/44123f859840818da65fead6ab0c1e8a
- Notion Plan, research and engineering: https://app.notion.com/p/44123f85984081488884ed03bcf6b8ee
- Done means: merged, and for anything touching sound, camera or the link, tried on real phones
- Skills: `/plan-work` and `/ship` (pointers to `sayanb90/dev-kit`)
