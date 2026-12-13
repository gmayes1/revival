# Revival

## 1970-06-24 Capitol Theatre, Port Chester NY (late show, partial)
- Source: archive.org `gd_nrps70-06-24.aud.pcrp5.23062.sbeok.flacf`, Ken & Judy Lee audience cassette (Sony TC124, Sony dynamic mics). Credit the Lees on anything shared.
- Audience only, no known soundboard or official release. One etree entry suggests the date may be 7/10/70.
- Non-commercial only.

## Findings
- Medley LD5T03-T10 runs 15.2 cents slow (estimator bias -2 c on harmonic chords); NRPS set reads -40 c, early acoustic -27 c, so speed varies per cassette side. Mains hum is transfer-chain 60.00 Hz, no clock.
- Bandwidth ends near 4.5 kHz. Crowd sits at -23 dB vs -16 dB total. Hiss is low (-59 dB). Bass models find little bass; low end handled with EQ.

## Pipeline
`swift/` tuning, speed, mix (AVAudioEngine offline). Stems via audio-separator on MPS: mel_band_roformer_crowd, denoise_mel_band_roformer, vocals_mel_band_roformer, htdemucs_ft. `scripts_stems.sh`.

## Matrix findings (2026-12-12)
- Ten 6/24/70 items circulate. Harlan (`gd1970-06-24.late.aud.harlan.9330`) is the same recording as Lee: side (L-R) coherence equals mid coherence on 1 s windows. Lai is also Lee.
- Cooper (`gd1970-06-24.124175.cooper.berger.flac16`) is an independent recording. Its deck ran about 58 cents slow; the tuning estimator folds at +-50 c and read +40. Corrected St. Stephen lengths match Lee within 0.13%. Cooper has about 7 dB more energy at 4.5-5.5 kHz.
- Independent tapes are not waveform-coherent (GCC-PHAT finds nothing above noise between Lee and Cooper); alignment only holds at onset-envelope level (~10 ms). Combining has to be magnitude-domain.
- vDSP.FFT<DSPSplitComplex>.transform is not an n-point complex FFT. CFFT now uses vDSP.DiscreteFourierTransform .complexComplex. Matrix results from before that fix are void.

## Bass (2026-12-12)
- Low peaks at 109/164/219/246/328 Hz are the band's notes (A Mixolydian), not room modes; no notching.
- Neither Demucs nor Logic Pro 13 Stem Splitter finds a bass stem on this tape (Logic bass stem -57 dB vs mix -15.6 dB); the bass sits inside the guitar/other stem and the 130-260 Hz hump.
- `revival bass`: linked-stereo STFT dynamic cut of the 130-260 Hz hump against 300-1200 Hz, lift 45-110 Hz, high-pass 35 Hz. Swift Testing suite in swift/Tests.

## Bass line (2026-12-12)
- `revival bassline`: whitened harmonic-sum pitch tracker (38-130 Hz, analysis up to 330 Hz, fundamental required) + Viterbi, then a harmonic comb mask with a spectral-smoothness cap. bass + rest nulls to the input.
- Clip (from ft_bass+ft_other+ft_residual): voiced 83%, pitch classes A 41 / E 21 / D 13 / B 6 / G 5 (all in A Mixolydian), comb at the tracked pitch captures +11.4 dB more than a tritone-shifted comb and +5.9 dB more than a time-shuffled one.
- Logic Pro 13 bass stem and Demucs ft_bass are too faint (-57 / -40 dB) to be references; agreement with them is about 50%.
- Full-show per-minute swings vs the tape come from the +5 dB vocal stem in sung minutes, not the limiter (<=1.9 dB) or the crowd model.

## Edit verification protocol (pre-registered 2026-12-12, before any measurement)
There is no clean reference for this show, so "best" is decided by fixed criteria plus a blind listening test by Mayes. Criteria below are fixed before measuring.
- Candidates: bass line {none, +3 (stem -7.7 dB), +6 (stem 0 dB)} x vocals {+5, +2} = 6. Each is rendered full length through the real chain (mix, `revival bass`, `revival master` at -16 LUFS / -1 dBFS) to scratch/.
- Gates (any failure eliminates a candidate): integrated loudness within 0.1 LU of -16; true peak (4x oversampled) <= -1.0 dBTP; limiter gain reduction <= 1 dB in every 400 ms block.
- Vocals decision: per-minute loudness contour of each candidate minus its mean, compared with the tape's own contour minus its mean. Sung minutes = minutes where the vocal stem's integrated loudness is within 12 LU of the tape's. The vocal level with the lower RMS contour deviation over sung minutes wins; verified only if it is lower by at least 0.5 LU, otherwise preference.
- Bass line validity: `revival bassline` run on each full minute of the full-show low-music sum. A minute passes if voiced >= 50%, tritone decoy >= +3 dB, shuffled decoy >= +3 dB, octave jumps <= 15/min. If more than 25% of minutes fail, the bass-line candidates are eliminated.
- Bass line level: on each excerpt, R = level(40-130 Hz) - level(260-1000 Hz). Cooper (independent tape) is a usable reference only if it covers the excerpt and its own 130-260 Hz hump, level(130-260) - level(260-1000), is at least 2 dB below Lee's. The candidate level whose median R is closest to Cooper's median R wins; verified only if closer than the next level by at least 1 dB, otherwise preference.
- Excerpts (30 s, centred in the minute): the two quietest and the loudest tape minutes by integrated loudness, the minute with the highest vocal share and the loud-half minute with the lowest vocal share.
- Blind test: surviving candidates plus the hidden original and a 3.5 kHz low-pass anchor, each excerpt level-matched to 0.1 LU, condition order shuffled per screen, each excerpt shown twice. Session counts if the anchor is rated lowest on at least 75% of screens. The winner is the highest median rating; it is called better than another condition only if a one-sided Wilcoxon signed-rank test over the paired ratings gives p < 0.05 after Holm correction.
- Amendment after the first render, before any comparison between candidates: every candidate read -0.86 to -0.96 dBTP because `revival master` capped sample peak. Master now caps true peak (4x, 49-tap Hann-windowed sinc as in libebur128; reads 0 to +0.1 dB high, never low). The gate measures true peak with the same filter. All six candidates are re-rendered. Gain reduction per 400 ms block = median(output - input level) minus the block's (output - input) level, over blocks within 50 dB of the loudest.
- Amendment 2 (Mayes, after the gate results): the blind test includes all six candidates, not only the strict gate survivor. Gate misses were 0.06-0.17 LU loudness and single 400 ms blocks at 1.07 and 1.24 dB gain reduction.
- Decision (Mayes, 2026-12-12): skip the blind test; ship no added bass line, vocals +2. Full show rendered to out/ (null against the verified candidate render: identical).
- Decision changed (Mayes, 2026-12-12): ship bass line +6 (stem at 0 dB, ft_other's EQ), vocals +2. scripts_fullmix.sh now builds the bass line from ft_bass+ft_other+ft_residual. Render: -16.06 LUFS, -1.00 dBTP, max 400 ms gain reduction 0.72 dB (passes every gate); nulls to -131 dB against the candidate render.
