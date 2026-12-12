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
