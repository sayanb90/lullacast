# Which model hears a cry or a whine?

SCRUM-395. A measured recommendation for the ticket that builds detection into the app. Nothing here ships in the app.

## Recommendation

**Use CED-tiny (int8), one model for both profiles.** On clips it had not been tuned on, it caught 79% of cries as recorded; YAMNet, held to
the same false-alarm limits, caught 50%. In the "across the room" version it caught 41% against 7%. **It is a starting point, not
something to rely on yet:** it misses too many distant cries, and it mistakes some happy babble for crying.

| Profile | Classes, highest score counts | Threshold | Must last |
|---|---|---|---|
| Baby | Baby cry, infant cry; Crying, sobbing | 0.15 | 2 s of the last 5 s |
| Pet | Bark, Yip, Howl, Bow-wow, Whimper (dog), Growling, Meow, Caterwaul, Dog, Cat | 0.40 | 2 s of the last 8 s |

The model looks at the last 3 seconds, once a second. "2 s of the last 5 s" means that at least 2 of the last 5 looks score at or above the
threshold. Alarms within a minute of the last one count as the same alarm. `rule.py` is the whole rule.

Looks overlap, so this rule rejects a single odd score. It does **not** reject a short sound: one loud yelp can be inside three looks.

The baby row is what tuning chose. **The pet row is not.** Tuning chose 0.30, which then gave 0.42 false alarms an hour on the held-out
recordings, well over the 0.1 aimed for. 0.40 gave 0.17, still over. It was picked after seeing those results, so it needs
checking on new recordings.

## Results on the held-out part

Share of clips that raise an alarm. "Across the room" is an echo, 20 dB quieter, with room noise 5 dB below the sound.

| | Clips (sources) | As recorded | 20 dB quieter | Room noise as loud | Across the room |
|---|---|---|---|---|---|
| **Baby, CED-tiny at 0.15** | | | | | |
| Crying | 179 (117) | 79% | 62% | 62% | 41% |
| Happy baby (should not alarm) | 18 (7) | 28% | 17% | 28% | 0% |
| All other everyday sounds (should not) | 262 | 0% | 0% | 0% | 0% |
| **Pet, CED-tiny at 0.40** | | | | | |
| Dog whining | 13 (11) | 85% | 62% | 62% | 69% |
| Dog barking | 47 (39) | 94% | 72% | 51% | 30% |
| Dog howling | 12 (6) | 67% | 42% | 33% | 42% |
| Cat meowing | 19 (19) | 84% | 58% | 74% | 68% |

False alarms on 24.0 hours of held-out long recordings (fans, rain, speech, meetings, television, music, lullabies, outdoors, rooms):

| | Alarms | Per hour | 95% interval |
|---|---|---|---|
| Baby, CED-tiny at 0.15 | 1 (television) | 0.04 | 0.00-0.23 |
| Pet, CED-tiny at 0.40 | 4 (2 television, 2 speech) | 0.17 | 0.05-0.43 |
| Pet, CED-tiny at 0.30, as tuned | 10 (5 television, 4 speech, 1 outdoors) | 0.42 | 0.20-0.77 |

**These hours cannot show "less than one a night".** Even no alarm at all in 24 hours would only rule out more than about 0.15 an hour, or
1.5 in a ten-hour night. Fans, rain, music and lullabies raised none.

The other models, each with the setting tuning chose for it. "Average" weighs every sound and all five versions equally.

| Model | Baby: average caught | Baby: false per hour | Pet: average caught | Pet: false per hour |
|---|---|---|---|---|
| YAMNet | 28% | 0.00 | 69% | 0.12 |
| **CED-tiny** | 62% | 0.04 | 74% | 0.42 |
| CED-mini | 66% | 0.00 | 76% | 0.42 |

Tuning put CED-tiny and CED-mini level (CED-mini better for babies, CED-tiny for pets), so the smaller was chosen. CED-mini did slightly
better here, by less than data this size can tell apart. It takes the same input and gives the same classes, so it is an easy swap.

YAMNet's weakness is not the strict happy-baby limit: even at 0.05 it caught 54% of cries on average, with more false clips than CED-tiny had at 77%.
**For pets alone, YAMNet is at least as good:** 69% on average with 0.12 false alarms an hour, against 64% with 0.17 for
CED-tiny at 0.40, and about a sixth of the work. CED-tiny is recommended because one model has to serve both profiles.

[results/tables.md](results/tables.md) has every model, sound and version. `results/results.json` adds each false alarm's time and
the effect of every threshold.

## The models

| | Licence | File | Time per second of sound | Window, step |
|---|---|---|---|---|
| YAMNet | Apache-2.0 | 4.1 MB | 2.5 ms | 0.975 s, 0.49 s |
| CED-tiny, int8 | Apache-2.0 | 6.1 MB | 14.4 ms | 3 s, 1 s |
| CED-mini, int8 | Apache-2.0 | 10.5 MB | 15.5 ms | 3 s, 1 s |

Timed on one core of a cloud Intel Xeon at 2.10 GHz. **Not measured on a phone:** speed, battery, heat and what the runtime adds to the app.

- Apache-2.0 allows commercial use. [YAMNet](https://huggingface.co/litert-community/MediaPipe-AudioClassifier-YAMNet): this exact file.
  [CED-tiny](https://huggingface.co/mispeech/ced-tiny) and [CED-mini](https://huggingface.co/mispeech/ced-mini): the authors' pages. The
  [ONNX copies](https://huggingface.co/k2-fsa/sherpa-onnx-ced-tiny-audio-tagging-2024-04-19) used here state no licence of their own.
- YAMNet runs in LiteRT (TensorFlow Lite). CED runs in sherpa-onnx, whose [Flutter plugin](https://pub.dev/packages/sherpa_onnx) lists
  Android and iOS. Neither was run on a phone here.

## The sounds

`manifest.csv` lists all 1,126 clips and 255 long recordings with source, author, licence, split and checksum. **None forbids commercial use.**

| Source | Used for | Licence |
|---|---|---|
| [FSD50K](https://zenodo.org/records/4060432) | Dogs, cats, some babies, everyday sounds | Per clip: only CC0 and CC BY taken |
| [ESC-10](https://github.com/karolpiczak/ESC-50) | Some cries and barks | Per clip: only CC0 and CC BY taken |
| [donateacry](https://github.com/gveres/donateacry-corpus) | Most cries, recorded by parents' phones | ODbL / DbCL |
| [archive.org](https://archive.org), LibriVox | Fans, rain, television, stories, music, outdoors | CC0, CC BY, or public domain as marked by the uploader (not verified) |
| [AMI](https://groups.inf.ed.ac.uk/ami/corpus/) | Meetings through a distant microphone | CC BY 4.0 |
| [DEMAND](https://zenodo.org/records/1227121) | Rooms, and the noise mixed into clips | CC BY 4.0 |

Left out because they forbid commercial use: the rest of ESC-50, the CC BY-NC clips in FSD50K, CHiME-Home, the DCASE 2018 home
recordings (SINS) and CatMeows. FSD50K's Sampling+ clips were left out too.

`clips/` holds sixteen CC0 clips (1.7 MB), converted to 16 kHz mono, for a quick listen or an app test. The rest is only downloaded.

**How they were chosen.** Whines, howls and most non-phone cries were picked by title, tags and description. The rest were drawn at random by label,
mostly one per uploader, and at most two cries per phone. Nobody listened to them, so some labels will be wrong.

**Splits.** Every clip uploader, phone, show, album or meeting is wholly in the tuning part (576 clips, 15.4 hours) or wholly in the held-out part (550
clips, 24.0 hours). One exception: most fan recordings, on both sides, come from one uploader. A tuning setting had to stay within 0.1 false alarms an hour, 2% of everyday clips and 10% of happy-baby clips;
among those, the one that caught most won. That limit and the split were fixed before the held-out part was used.

## What these numbers cannot tell us

- **The data is small.** Held out: 13 whines from 11 sources, 12 howls from 6, 18 happy-baby clips from 7. One more or one fewer moves those rows by 6 to 8 points.
  All five happy-baby false alarms come from two babies.
- **"Across the room" is computed**, not recorded. No phone microphone, automatic gain, cot, closed door or real bedroom was involved.
- **There is no real night.** Only 21 minutes were recorded in quiet rooms, and no long recording of a sleeping baby's or a pet's home was free to use commercially.
- **Clips last 30 seconds at most, and many cries about 7.** They cannot show whether waiting longer, such as 10 seconds of crying, would cut false alarms from
  happy babies, or how soon a real crying spell is noticed. A real spell gives the rule more chances than one clip does.
- **Long recordings were used at their recorded loudness only.** Television false alarms may include real animals or babies on screen; nobody checked.
- **The two profiles overlap.** The pet setting tuned at 0.30 alarms on 10% of baby cries; the baby setting alarmed on 1 of 91 animal clips.
- All three models learned from AudioSet. Its overlap with these recordings was not checked.

## Before this ships

1. Record a few full nights in real homes on real phones, with nothing happening, and count false alarms. That is the only way to test "one a night is too many".
2. Record happy babies and distant cries. Those are the two weak spots, and a phone near the cot matters more than the threshold.
3. Time CED-tiny on an old Android phone and an iPhone with the screen off.

## Run it

Needs Python 3.11 or later, `ffmpeg` and about 5 GB. In this folder:

    pip install -r requirements.txt
    python -m unittest          # the alarm rule
    python fetch.py             # download everything and check it against its checksum
    python score.py             # run the models, about 20 minutes on 4 cores
    python score.py --speed     # time the models on one core
    python evaluate.py          # choose on the tuning part, measure on the held-out part

Downloads and scores stay in `cache/`, which git ignores. archive.org can be slow; `fetch.py` carries on where it stopped.
