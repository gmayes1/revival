"""prepare.py <dir with gd70-11-06d1t03..06.flac> <out.wav>: join, correct speed by -19.5 cents, restore treble."""
import sys

import numpy as np
import soundfile as sf
from scipy.signal import firwin2, oaconvolve, resample_poly

RATE = 44100
CURVE = [(0, 0), (900, 0), (1700, 3.5), (3000, 9), (4500, 14), (6500, 17), (8500, 17), (10500, 6), (12500, -20), (22050, -40)]

source, out = sys.argv[1:3]
x = np.concatenate([sf.read(f"{source}/gd70-11-06d1t0{n}.flac")[0] for n in (3, 4, 5, 6)])
x = resample_poly(x, 625, 618, axis=0, window=("kaiser", 12))
fir = firwin2(4095, [f for f, _ in CURVE], [10 ** (g / 20) for _, g in CURVE], fs=RATE)
y = np.stack([oaconvolve(c, fir, "same") for c in x.T], 1)
y *= min(1, 0.98 / np.abs(y).max())
sf.write(out, y.astype("f4"), RATE, "FLOAT")
