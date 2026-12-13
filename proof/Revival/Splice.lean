import Mathlib

namespace Revival.Splice

open Real

noncomputable def rise (x a b : ℝ) : ℝ :=
  if x ≤ a then 0 else if b ≤ x then 1 else sin (π / 2 * ((x - a) / (b - a)))

lemma rise_mem {a b : ℝ} (hab : a < b) (x : ℝ) : 0 ≤ rise x a b ∧ rise x a b ≤ 1 := by
  unfold rise
  split_ifs with h1 h2
  · exact ⟨le_rfl, zero_le_one⟩
  · exact ⟨zero_le_one, le_rfl⟩
  · push Not at h1 h2
    have hu0 : 0 ≤ (x - a) / (b - a) := div_nonneg (by linarith) (by linarith)
    have hu1 : (x - a) / (b - a) ≤ 1 := by rw [div_le_one (by linarith)]; linarith
    refine ⟨sin_nonneg_of_nonneg_of_le_pi (by positivity) ?_, sin_le_one _⟩
    nlinarith [pi_pos]

noncomputable def cooperWeight (f : ℝ) : ℝ := rise f 3900 4700 * (1 - rise f 6800 7800)

noncomputable def leeWeight (f : ℝ) : ℝ := sqrt (1 - cooperWeight f ^ 2)

theorem cooperWeight_mem (f : ℝ) : 0 ≤ cooperWeight f ∧ cooperWeight f ≤ 1 := by
  obtain ⟨a0, a1⟩ := rise_mem (by norm_num : (3900 : ℝ) < 4700) f
  obtain ⟨b0, b1⟩ := rise_mem (by norm_num : (6800 : ℝ) < 7800) f
  unfold cooperWeight
  exact ⟨mul_nonneg a0 (by linarith), by nlinarith [mul_nonneg a0 b0]⟩

theorem power_complementary (f : ℝ) : leeWeight f ^ 2 + cooperWeight f ^ 2 = 1 := by
  obtain ⟨w0, w1⟩ := cooperWeight_mem f
  unfold leeWeight
  rw [sq_sqrt (by nlinarith)]
  ring

theorem below_seam {f : ℝ} (h : f ≤ 3900) : cooperWeight f = 0 ∧ leeWeight f = 1 := by
  have hw : cooperWeight f = 0 := by
    unfold cooperWeight rise
    simp [h]
  refine ⟨hw, ?_⟩
  unfold leeWeight
  rw [hw]
  norm_num

theorem above_top {f : ℝ} (h : 7800 ≤ f) : cooperWeight f = 0 ∧ leeWeight f = 1 := by
  have hw : cooperWeight f = 0 := by
    unfold cooperWeight
    have : rise f 6800 7800 = 1 := by
      unfold rise
      simp [show ¬ f ≤ 6800 by linarith, h]
    rw [this]
    ring
  refine ⟨hw, ?_⟩
  unfold leeWeight
  rw [hw]
  norm_num

noncomputable def output (cover gain f lee cooper : ℝ) : ℝ :=
  ((1 - cover) + cover * leeWeight f) * lee + gain * cover * cooperWeight f * cooper

theorem lee_untouched_below_seam {f : ℝ} (h : f ≤ 3900) (cover gain lee cooper : ℝ) :
    output cover gain f lee cooper = lee := by
  obtain ⟨hw, hk⟩ := below_seam h
  unfold output
  rw [hw, hk]
  ring

theorem lee_untouched_without_cover (gain f lee cooper : ℝ) :
    output 0 gain f lee cooper = lee := by
  unfold output
  ring

end Revival.Splice
