# Sounds

Lullabies and calming sounds for the Station, and the catalogue that names them. Our own code makes every one from nothing: no
recordings, samples, soundfonts, other people's arrangements or music-generating services.

These four are placeholders: the final sounds are to be chosen before launch.

    dart run tool/generate.dart   # makes assets/ again; needs ffmpeg, only to compress
    dart test                     # measures the files that ship; needs nothing else

`tool/src/scores.dart` holds the notes, `tool/src/synth.dart` the instruments.

## What is in it

| Sound | Length | LUFS | Loudest 0.4 s, LUFS | True peak, dBTP | Size |
|---|---|---|---|---|---|
| `brahms-lullaby` | 102.0 s | -23.0 | -16.7 | -6.7 | 1505 kB |
| `little-star` | 93.6 s | -23.0 | -16.8 | -9.0 | 1259 kB |
| `soft-hush` | 45.0 s | -23.0 | -22.5 | -8.7 | 2310 kB |
| `quiet-afternoon` | 76.8 s | -23.0 | -17.2 | -8.0 | 1140 kB |

Every sound is set to -23 LUFS (EBU R 128) with no peak above -6 dBTP. The tests fail if a file and its row disagree.

| Sound | What it is | Suits |
|---|---|---|
| `brahms-lullaby` | Two slow verses on a felt piano, the second with less under it | baby |
| `little-star` | Two slow verses on a soft music box | baby |
| `soft-hush` | Steady, dull noise, like rain heard from indoors | baby, pet |
| `quiet-afternoon` | Slow chords that melt into each other, and a few felt piano notes | pet |

## Playing them

- **Loop the whole file.** Each file is one exact turn of an endless sound: notes still ringing at the end carry on at the start.
  Use a player that joins the last sample to the first. Not yet tried on real phones.
- **Fade in with the player.** Set the volume from `fadeInVolume` for the first `fadeInLength`. The fade is not in the files,
  because it would come back as a dip on every turn.
- **Load by** `Sound.assetKey`. An app that depends on this package gets the files in its bundle.

**Why FLAC.** Android and iPhone both play it, and it gives back exactly the samples that went in. AAC and MP3 add a little silence at
each end, which many players leave in, so the loop would hiccup. The price is size: about 6 MB in all, several times what AAC would
take. One channel at 44.1 kHz keeps it down; a phone on a shelf is one speaker anyway.

## Rights

Only two melodies come from elsewhere. Both are in the public domain. The harmony under them, the playing and the sound are ours, and no
words are used. `soft-hush` is filtered random numbers and `quiet-afternoon` is our own piece.

### `brahms-lullaby`

*Wiegenlied* ("Guten Abend, gut' Nacht"), Op. 49 No. 4, by Johannes Brahms (1833-1897), published by Simrock in 1868. Brahms drew partly
on "S'is anderscht", a song Alexander Baumann (1814-1857) published in the 1840s; that is free for the same reasons.

We use the voice part in its original key, E flat, without its two small grace notes. The piano part under it is not Brahms's. The notes
were checked against a scan of [*Fifty Songs by Johannes Brahms*, 1910, page 84](https://archive.org/details/fiftysongswithpi01brah),
which prints the same melody in G flat, and against [Mutopia's edition](https://www.mutopiaproject.org/ftp/BrahmsJ/O49/Wiegenlied/).
We could not open the scan of the 1868 first edition.

### `little-star`

"Ah! vous dirai-je, maman", the tune now sung as "Twinkle, Twinkle, Little Star". Composer unknown; first printed in France in 1761.

We use the plain tune, moved from C to G. The notes were checked against a scan of the theme in
[a Paris print of Mozart's variations, about 1801](https://archive.org/details/b25645894), leaving out its dotted ornaments.
Nothing of Mozart's is used.

### Why they are free

| Where | Rule | Brahms | "Ah! vous dirai-je, maman" |
|---|---|---|---|
| US | Published more than 95 years ago | Published 1868 | Published 1761 |
| UK | 70 years after the author's death; if unknown, 70 after publication | Ended with 1967 | Long over |
| EU | The same (Directive 2006/116/EC) | Ended with 1967 | Long over |
| India | 60 years after the author's death; if unknown, 60 after publication (Copyright Act 1957, sections 22 and 23) | Ended with 1957 | Long over |

This is our reading, not a lawyer's.
