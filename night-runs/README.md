# Night runs

The evidence that a phone can be the Station for a whole night. This checks it, and exits 0 only if it is good:

    dart run tool/check_night_runs.dart

Until both nights below have been run, it fails. CI therefore runs only its tests.

## Run a night

One night with an Android phone as the Station, one with an iPhone. Use an empty room.

1. Set both phones to automatic time. Start the Station, then the Caregiver.
2. Leave them for more than 8 hours. Gaps do not count, so allow half an hour extra.
3. During the night play at least one recorded clip near the Station, and over the two nights at least one cry and one whine. Leave a
   minute between clips. Show the video twice, talk back once and play a lullaby once.
4. End with the app's own Stop button, on the Station first. A log without a stop looks like a phone that died.
5. On each phone, open Lullacast and tap **Share the last night log**. Put the two logs in a folder here, one folder for each night. Any folder name will do:

       night-runs/android/station-20260101210000.jsonl
       night-runs/android/caregiver-20260101210012.jsonl

Every night in this folder has to pass. To replace a failed night, delete its folder; git keeps it.

## What passes

- **8 hours of listening**, from when the Caregiver first hears the Station. Gaps are taken off.
- **Every gap of 45 seconds or more rang the Caregiver's phone within 45 seconds.** The promise is about 30. The other 15 cover what the
  logs cannot show: the last line may be 10 seconds older than the failure, and the phones act on timers of a few seconds. A gap is a
  Station that writes nothing, a microphone that hears nothing, or a lost connection. A log that simply ends is a gap too.
- **The Caregiver's app never stopped working** for 45 seconds, because then it could not ring.
- **It never showed "Listening" while the Station's log says it was not.**
- **Every clip was detected** as the right sound within 30 seconds, each by a detection of its own.
- **Video twice, talk-back and a lullaby** were used.
- **The logs are whole.** Each line is numbered, so a missing one shows. Only a line cut off by the app being killed is forgiven.

## Two phones, two clocks

The phones' clocks may differ by minutes. The Station puts its time in its heartbeat, and the Caregiver's log notes it once a minute beside
its own. The check uses the notes nearest to each moment to move the Station's times onto the Caregiver's clock. The Station's clock may
even jump ahead during the night. A clock that jumps back is refused, because the order of events is then unsure.

## What is in a log

Times, numbers, yes or no, and a fixed list of words. Never sound, pictures, network addresses, pairing codes or names. The times do show
when the phones were running, and this repository is public.
