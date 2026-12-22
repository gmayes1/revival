import Revival.Rule

namespace Revival

/-- The 1970-11-06 master as measured: -16.01 LUFS, -1.10 dBTP, 0.90 dB most limiting in a 400 ms block.
Vocal contour and low-band ratio were not measured, so the gates are proved for every value of them. -/
def weinberg (contourSung medianR : Int) : Candidate :=
  { name := "1970-11-06", bassline := 0, vocals := 2, lufs := -1601, truePeak := -110,
    maxGainReduction := 90, contourSung, medianR }

theorem weinberg_passes_gates (contourSung medianR : Int) :
    passesGates (weinberg contourSung medianR) = true := rfl

end Revival
