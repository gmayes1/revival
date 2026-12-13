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
