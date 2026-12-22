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

## Cooper top-end splice (2026-12-13)
- Measured on St. Stephen (Lee 1729.3 s + 140 s). Cooper's band holds to about 6.5 kHz and is noise above 7.5 kHz, like Lee's. The extra is roughly 4.5–7 kHz.
- `revival align`: 1500–4000 Hz log-energy envelope, 30 ms smoothing, 400 ms baseline removed, 1 ms blocks (44 samples). Window 10 s, hop 0.5 s, NCC search ±200 ms then ±40 ms on the warped result. Cooper drifts 4–45 ms against Lee over 140 s (wow). Coverage 80.7%. Residual by the tracker's own measure: median 1.15 ms, 90th 3.1 ms.
- `revival splice`: Cooper (crowd model removed) replaces 3.9–7.8 kHz with power-complementary sine ramps. The gain is matched in the 3.9–4.7 kHz seam over 4 s windows and held within ±6 dB of the clip median, because the crowd model empties Cooper's highs during applause.
- Level-matched after the full chain, against Lee's own highs EQ'd to the same long-term spectrum (`revival matchhighs`), the modulation depth is a tie: 4–5 / 5–6 / 6–7 kHz are 16.7 / 16.4 / 15.5 dB (Lee EQ) vs 14.5 / 16.1 / 16.5 dB (splice). No measured advantage. The choice is by ear.
- The separators react to the new highs. Splice vs current below 3.5 kHz after the chain differs at −23.4 dB.
- Decision (Mayes, 2026-12-13, by ear on the level-matched 45–75 s clips): the current chain wins. The Lee-EQ control sounds hissy; the Cooper splice sounds hollow next to it. Cooper stays a reference only, and the release and lineage card are unchanged.

## St. Stephen key and phrases (2026-12-13, `revival key`, proved in proof/Revival/Key.lean and Phrase.lean)
- MusicUnderstanding: E major over the whole 120 s clip (it only offers major and minor).
- Tracked bass (salience-weighted): E 44%, A 30%, D 12%, D# 1%. The roots are I, IV and bVII of E.
- Chroma of the music stem: the best of the 12 diatonic collections is A major's notes, which are E Mixolydian (679‰ in scale vs 652‰ for E major). It is a small margin; the bass playing D, not D#, carries the Mixolydian call. Dark Star's tracked bass fits A Mixolydian instead.
- Beats: about 125 BPM before 24.33 s and about 88 BPM after it, by the analyser's beat spacing.
- All nine restoration points are Apple phrase starts, and eight are section starts (40.58 s is phrase-only). Two of the eight tape returns (35.17, 51.08 s) are phrase starts; the rest fall one bar into a two-bar phrase.
- 2026-12-13: tape returns moved to the Apple phrase start before each restoration (22.49, 35.17, 51.08, 61.85, 72.50, 83.62, 94.58, 105.28 s), so each section plays one phrase of tape then one restored. Tape now plays 45.4 s of 120 (was 33.9 s). Restoration switch times unchanged. Proved in proof/Revival/Phrase.lean.

## Setlist videos (2026-12-13)
- `revival visualize ... --title T [--part P]` now plans each song from MusicUnderstanding: restorations at section starts (gaps over 32 s split at the phrase nearest the middle, an opening over 16 s split the same way, sections under 8 s apart merged), tape returns at the phrase start before each restoration, the stem view in the first restored stretch from the third on that lasts 10 s, and the camera path retimed so its stem-view shot lands there. On St. Stephen this reproduces the hand-picked switch times exactly.
- All seven other songs rendered as 120 s from the start of each track (10 s pre-roll; Dark Star 1 padded). Every tape return is a phrase start. Track starts in the corrected medley: 0, 596.16, 984.44, 1380.39, 1558.23, 1739.30, 2112.56, 2388.07 s (source lengths x 0.991259).
- Structure analysis was not repeatable once: I Know You Rider's sections changed between the first and later runs; the render used the later, repeatable result.

## Sync of the video to the music (2026-12-13)

Measured on St. Stephen before the fix:

- The white line was off screen in 19.5% of frames (13.8–21.3 s, 52.2–52.7 s, 63.8–72.8 s, 107.1–113.4 s), so three tape/restoration switches (67.18, 72.50, 110.62 s) happened out of view. Camera keys with the eye past the playhead caused it.
- Flashes followed a quarter-note grid: 60% landed within 30 ms of a drum hit, and 80% of drum hits got none.
- Terrain, MetalFX and container timing were already in sync (lag 0 frames).

Changes:

- `keepingPlayheadInView` moves any camera key back until at least 60% of the line is in frame and adds keys where a swing would lose it. Off screen: 19.5% to 0% on all eight songs (`revival syncreport`).
- Pulses and ripples come from spectral-flux onsets of the audio being played (`revival onsets`; n = 1024, hop 128, 30 Hz–9 kHz, rolling-median threshold, 90 ms minimum gap, +8 ms calibration), accented on bars. On synthetic clicks the timing error is within 1.6 ms.
- End to end on the delivered St. Stephen file, the correlation between brightness rises and audio attacks went from 0.21 to 0.34 at the line and 0.20 to 0.39 for the whole frame, peak still at lag 0.

MusicUnderstanding's rhythm and structure results vary a little between runs, so camera retiming and bar accents can shift by a few milliseconds from one render to the next; onsets are repeatable.

## Native 4K, motion blur, finer terrain, drum onsets (2026-12-13)

Renderer:

- MetalFX is gone. The scene renders at 3840×2160 and each frame is the average of 16 sub-frames in linear light, each with its own Halton sub-pixel offset and its own time across a 180° shutter, so moving lines blur along their path and edges are antialiased. Text and panels are drawn after the average, so they stay sharp. Line widths scale with the output (2 px per 1080p pixel).
- The terrain scrolls at 120 rows per second instead of 60, by fractional row offsets, so the scroll no longer steps one row per frame. Wave lead, crest shape and fades keep their old units, so the Lean wave proofs still apply.
- The terrain spectrum uses a 4096-point window below 160 Hz, 2048 from 160 to 640 Hz and 1024 above, crossfaded over half an octave, with each band's gain matched to the 4096 window over the clip.
- MusicUnderstanding results are cached next to the audio (`<audio>.timeline.json`), so re-renders use the same plan.
- Render time for St. Stephen (7200 frames plus the card) went from about 2 min to 6 min.
- Frame-to-frame change on the delivered file: median 7.70 to 6.54 (grey levels at 960×540), 99th percentile 14.64 to 12.42.

Onsets:

- Flashes now come from the separated drum stem (`revival onsets --mode drums`): per-band SuperFlux (30–150 Hz, 150 Hz–4 kHz, 4–16 kHz at half weight, n = 1024, hop 128, flux against a one-bin max filter two frames back), peaks gated by summed flux (10% of its 99.5th percentile), bands merged within 30 ms, 90 ms minimum gap, +4.8 ms calibration. Where the drums are more than 24 dB under their loud level, mix onsets fill in at 0.6 strength (`--mode show`).
- Evaluation: synthetic kicks, snares, hats and toms at known times mixed at real drum level into the non-drum stems of St. Stephen (tuning) and China Cat Sunflower (held out), then separated again with htdemucs_ft. At ±30 ms, unmasked:
  - St. Stephen bed: old mix detector P 0.63 R 0.92 F 0.75, timing +3.4 ms (abs 4.3); drum detector P 1.00 R 0.94 F 0.97, +0.4 ms (abs 1.6).
  - China Cat bed: old P 0.66 R 0.91 F 0.76, +3.6 ms (abs 4.2); drum detector P 0.99 R 0.90 F 0.94, +0.3 ms (abs 1.3).
- End to end on the delivered St. Stephen file, brightness rises against drum-stem attacks went from 0.23 to 0.29 at the line and 0.29 to 0.36 for the whole frame (lag 0; the whole frame peaks at 0.38 one frame later). Against full-mix attacks they fell from 0.34 to 0.19 and 0.39 to 0.23, as expected now that guitar and vocal attacks no longer flash.
- Finer terrain, on a numpy model of the band energies rather than the Swift field: correlation of terrain rises with drum hits went from 0.13 to 0.17 (640 Hz–4.5 kHz) and 0.16 to 0.18 (160–640 Hz).
- Output precision (same day): the composite now writes 16-bit float with an explicit sRGB encode, so the look is unchanged (mean level 0.155 against 0.153 on the old 8-bit frame) but dark gradients keep 10-bit steps. `visualize ... out.mov` writes a ProRes 422 HQ master with 24-bit PCM audio (St. Stephen: 24 GB, 7 min); `.mp4` still writes HEVC, now Main10. Delivery clips are encoded once from the master (x264 CRF 12, slower preset): the 51 s X clip is 101 Mbit/s and measures 47.0 dB PSNR (luma) and SSIM 0.9935 against the master.

## 1970-11-06 Capitol Theatre, Port Chester NY: jam > Not Fade Away > Goin' Down the Road > Not Fade Away > Caution (2026-12-22)
- Source: archive.org `gd1970-11-06.aud.weinberg.moore-berger.119818.flac16`, tracks 3-6, joined without gaps. Marty Weinberg's audience reel (AKG D190E, Uher 4000L), Jerry Moore's copy, transferred by Rob Berger. No known soundboard. Credit all three. Non-commercial only.
- Chosen over the Lee/Tamarkin composite (17183) of the same show: that one has its 130-260 Hz hump at +16 to +20 dB against 300-1200 Hz, Weinberg +8 to +9.
- Speed: spectral peaks sit 19.5 cents sharp of A440 (tracks 3-6 read +20, +13, +15, +23). Corrected by a constant 19.5. This assumes the band tuned to A440.
- Treble: 2.5-8 kHz is 10-17 dB down, but each band still moves 20-24 dB between its quietest and loudest moments, so it is music and not hiss. Lifted with a linear-phase curve before separation. On one minute of Goin' Down the Road that raised the drum stem from -28.3 to -18.1 dB against the instrumental.
- The denoise model removes nothing here (noise stem about -70 dB), so the stage is skipped.
- Made on Linux: `shows/1970-11-06/` ports `mix`, `bass` and `master` to Python. The limiter is a 5 ms look-ahead limiter, not Apple's, and loudness is pyloudnorm, not MusicUnderstanding. No tracked bass line.
- Stems sum back to the prepared source at -161 dB. Master: -16.01 LUFS, -1.10 dBTP, 0.90 dB most limiting in any 400 ms block. The three gates hold (`proof/Revival/Weinberg.lean`).
- EQ and stem levels are first guesses, not yet judged by ear.
