import Revival.Rule

namespace Revival

def cooperMedianR : Int := -788
def tapeMedianR : Int := -382

def candidates : List Candidate := [
  { name := "bassline-none_vocals+5", bassline := 0, vocals := 5, lufs := -1617, truePeak := -100, maxGainReduction := 70, contourSung := 187, medianR := -139 },
  { name := "bassline-none_vocals+2", bassline := 0, vocals := 2, lufs := -1608, truePeak := -100, maxGainReduction := 124, contourSung := 116, medianR := 46 },
  { name := "bassline-plus3_vocals+5", bassline := 3, vocals := 5, lufs := -1613, truePeak := -100, maxGainReduction := 66, contourSung := 177, medianR := 6 },
  { name := "bassline-plus3_vocals+2", bassline := 3, vocals := 2, lufs := -1609, truePeak := -100, maxGainReduction := 107, contourSung := 109, medianR := 158 },
  { name := "bassline-plus6_vocals+5", bassline := 6, vocals := 5, lufs := -1614, truePeak := -100, maxGainReduction := 61, contourSung := 165, medianR := 176 },
  { name := "bassline-plus6_vocals+2", bassline := 6, vocals := 2, lufs := -1606, truePeak := -100, maxGainReduction := 72, contourSung := 103, medianR := 299 }
]

end Revival
