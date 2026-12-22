# Revival

I restored an audience tape of the Grateful Dead's late-show Dark Star medley from the Capitol Theatre, Port Chester, New York, on 24 June 1970. Ken and Judy Lee taped it on a cassette deck from the audience. The work is done on a Mac, mostly in Swift with Apple's audio frameworks.

**Listen:** the restored medley (45.7 minutes, 24-bit FLAC, plus an AAC file for phones) is attached to the [latest release](https://github.com/gmayes1/revival/releases/latest).

Dark Star > Attics of My Life > Dark Star > Sugar Magnolia > Dark Star > St. Stephen > China Cat Sunflower > I Know You Rider

**Also in progress:** 6 November 1970, Capitol Theatre: jam > Not Fade Away > Goin' Down the Road > Not Fade Away > Caution, from Marty Weinberg's audience tape. See [NOTES.md](NOTES.md) and `shows/1970-11-06/run.sh`.

## Credits and source

- Recording: Ken and Judy Lee, audience cassette (Sony TC-124, Sony dynamic microphones).
- Transfer: archive.org item `gd_nrps70-06-24.aud.pcrp5.23062.sbeok.flacf`, tracks LD5T03 to LD5T10.
- Second source used as a reference: the independent Cooper audience recording, archive.org `gd1970-06-24.124175.cooper.berger.flac16`.
- Stem separation models, run with [audio-separator](https://github.com/nomadkaraoke/python-audio-separator): Mel-Band RoFormer crowd model (aufr33, viperx), Mel-Band RoFormer denoise model (aufr33), Mel-Band RoFormer vocals model, and HTDemucs fine-tuned.
- One etree entry suggests this set may be from 10 July 1970. I kept the date the transfer uses.

The restored audio is shared free, non-commercially, as audience tapes have always been traded. Don't sell it. Credit Ken and Judy Lee if you pass it on.

## What was wrong with the tape

These are measurements, not impressions.

- The deck ran 15.2 cents slow over this medley, so the band played sharp of where the tape puts them. The other cassette sides read differently (−40 and −27 cents), so the speed varied per side.
- The bandwidth ends near 4.5 kHz. Hiss is low, at −59 dB.
- The crowd sits at −23 dB against −16 dB for the whole recording.
- A 130–260 Hz hump from the room masks the band. The bass guitar is buried: neither HTDemucs nor Logic Pro's Stem Splitter finds a usable bass stem (−40 and −57 dB against −15.6 dB for the mix).

## What I did

1. Joined tracks LD5T03–T10 and corrected the speed by 15.2 cents (`scripts_source.sh`, `revival speed`).
2. Separated crowd, noise, vocals, drums, other and bass with the models above. Each split is exact: the parts sum back to the input (`scripts_fullshow.sh`).
3. Tracked the bass line myself (`revival bassline`): a whitened harmonic-sum pitch tracker with a Viterbi search over 38–130 Hz, then a harmonic comb mask on the tracked pitch. On the clip it was developed on, the comb captures 11.4 dB more than the same comb a tritone away and 5.9 dB more than a time-shuffled track. Across the full show, 36 of 45 minutes pass those checks.
4. Remixed (`revival mix`, offline AVAudioEngine): crowd down 20 dB, vocals up 2 dB, drums up 7 dB, the tracked bass line added at 0 dB, a 6 dB cut at 190 Hz on the guitars and bass line, presence lifts on the vocals (2.8 kHz) and drums (4 kHz), and a high shelf above 4.2 kHz.
5. Cut the 130–260 Hz hump dynamically and lifted 45–110 Hz (`revival bass`).
6. Mastered to −16 LUFS with a −1 dBTP true-peak ceiling (`revival master`, 4× oversampled peak measurement, loudness from Apple's MusicUnderstanding).

Everything after the stem separation runs in Swift, with Accelerate for the DSP.

## How the final edit was chosen

There's no clean recording of this show to compare against, so before measuring anything I wrote down how to choose between six versions: bass line {none, +3, +6} × vocals {+5, +2}. The protocol is in [NOTES.md](NOTES.md). Each version was rendered at full length through the real chain.

| Bass line | Vocals | Loudness (LUFS) | True peak (dBTP) | Max limiter reduction per 400 ms (dB) | Vocal contour error, sung minutes (LU) | Low-band ratio R (dB) |
|---|---|---|---|---|---|---|
| none | +5 | −16.17 | −1.00 | 0.70 | 1.87 | −1.4 |
| none | +2 | −16.08 | −1.00 | 1.24 | 1.16 | 0.5 |
| +3 | +5 | −16.13 | −1.00 | 0.66 | 1.77 | 0.1 |
| +3 | +2 | −16.09 | −1.00 | 1.07 | 1.09 | 1.6 |
| +6 | +5 | −16.14 | −1.00 | 0.61 | 1.65 | 1.8 |
| **+6** | **+2** | **−16.06** | **−1.00** | **0.72** | **1.03** | **3.0** |

- **Vocals at +2 follow the tape's own loudness contour better than +5**, by 0.62 to 0.71 LU at every bass level, over the 25 sung minutes. That clears the 0.5 LU threshold I set in advance.
- **Bass line +6 with vocals +2 is the only version that passes every technical check**: loudness within 0.1 LU of −16, true peak at or below −1 dBTP, and no 400 ms block turned down more than 1 dB by the limiter.
- **The bass-level test didn't settle the bass line.** It compares the low-band ratio R with the Cooper tape (median −7.9 dB). Cooper has far less low bass than the Lee tape, and every version is further from it than the untouched tape is, so that test mostly rewards the version with the least bass. I chose bass line +6 by preference.

The [proof/](proof/) folder is a Lean 4 project that states these rules and proves what they give on the measured numbers (no `sorry`, no `native_decide`). It proves that the decision rules were applied correctly. It doesn't prove which version sounds best.

## Reproduce

Needs macOS 27, Swift 6.4, [uv](https://docs.astral.sh/uv/) and ffmpeg. Put the archive.org FLACs in `sources/1970-06-24/`, then:

```bash
cd swift && swift build -c release && swift test && cd ..
./scripts_source.sh
./scripts_fullshow.sh
./scripts_fullmix.sh
```

The output lands in `out/`. The separation models download on first use.

## License

The code is MIT licensed (see [LICENSE](LICENSE)). The recordings and the restored audio are not covered by it.
