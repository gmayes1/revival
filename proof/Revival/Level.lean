import Mathlib

namespace Revival.Level

noncomputable def powerLevel (energy : ℝ) : ℝ := 10 * Real.logb 10 energy

noncomputable def amplitudeLevel (amplitude : ℝ) : ℝ := 20 * Real.logb 10 amplitude

theorem amplitude_formula_doubles_power (energy : ℝ) :
    amplitudeLevel energy = 2 * powerLevel energy := by
  unfold amplitudeLevel powerLevel
  ring

theorem powerLevel_sq (amplitude : ℝ) :
    powerLevel (amplitude ^ 2) = amplitudeLevel amplitude := by
  unfold amplitudeLevel powerLevel
  rw [Real.logb_pow]
  push_cast
  ring

theorem powerLevel_change {gain energy : ℝ} (hg : gain ≠ 0) (he : energy ≠ 0) :
    powerLevel (gain ^ 2 * energy) - powerLevel energy = amplitudeLevel gain := by
  rw [← powerLevel_sq]
  unfold powerLevel
  rw [Real.logb_mul (pow_ne_zero 2 hg) he]
  ring

end Revival.Level
