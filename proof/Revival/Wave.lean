import Mathlib

namespace Revival.Wave

noncomputable def clamp01 (x : ℝ) : ℝ := max 0 (min 1 x)

noncomputable def smoothstep (x : ℝ) : ℝ := x ^ 2 * (3 - 2 * x)

noncomputable def restoredWeight (lead : ℝ) : ℝ := smoothstep (clamp01 ((lead + 3) / 17))

lemma clamp01_mem (x : ℝ) : 0 ≤ clamp01 x ∧ clamp01 x ≤ 1 := by
  unfold clamp01
  exact ⟨le_max_left _ _, max_le zero_le_one (min_le_left _ _)⟩

lemma clamp01_mono {x y : ℝ} (h : x ≤ y) : clamp01 x ≤ clamp01 y := by
  unfold clamp01
  exact max_le_max le_rfl (min_le_min le_rfl h)

lemma smoothstep_mono {x y : ℝ} (hx : 0 ≤ x) (hy : y ≤ 1) (h : x ≤ y) :
    smoothstep x ≤ smoothstep y := by
  unfold smoothstep
  have hd : 0 ≤ y - x := sub_nonneg.mpr h
  have key : y ^ 2 * (3 - 2 * y) - x ^ 2 * (3 - 2 * x) =
      (y - x) * (3 * (x + y) - 2 * (x ^ 2 + x * y + y ^ 2)) := by ring
  have hq : 0 ≤ 3 * (x + y) - 2 * (x ^ 2 + x * y + y ^ 2) := by
    nlinarith [mul_nonneg hx (sub_nonneg.mpr hy), mul_nonneg (le_trans hx h) (sub_nonneg.mpr hy),
      mul_nonneg hx (sub_nonneg.mpr (le_trans h hy))]
  nlinarith [mul_nonneg hd hq]

theorem restoredWeight_mono {a b : ℝ} (h : a ≤ b) : restoredWeight a ≤ restoredWeight b := by
  unfold restoredWeight
  exact smoothstep_mono (clamp01_mem _).1 (clamp01_mem _).2
    (clamp01_mono (div_le_div_of_nonneg_right (by linarith) (by norm_num)))

theorem restoredWeight_mem (lead : ℝ) : 0 ≤ restoredWeight lead ∧ restoredWeight lead ≤ 1 := by
  obtain ⟨h0, h1⟩ := clamp01_mem ((lead + 3) / 17)
  unfold restoredWeight smoothstep
  set x := clamp01 ((lead + 3) / 17)
  constructor
  · nlinarith [mul_nonneg h0 h0]
  · nlinarith [mul_nonneg (mul_nonneg (sub_nonneg.mpr h1) (sub_nonneg.mpr h1))
      (by linarith : (0 : ℝ) ≤ 1 + 2 * x)]

theorem restoredWeight_midpoint : restoredWeight (11 / 2) = 1 / 2 := by
  unfold restoredWeight clamp01 smoothstep
  norm_num

theorem switches_at_midpoint (lead : ℝ) : 1 / 2 ≤ restoredWeight lead ↔ 11 / 2 ≤ lead := by
  constructor
  · intro h
    by_contra hlt
    push Not at hlt
    obtain ⟨h0, _⟩ := clamp01_mem ((lead + 3) / 17)
    have hx : clamp01 ((lead + 3) / 17) < 1 / 2 := by
      unfold clamp01
      have hl : (lead + 3) / 17 < 1 / 2 := by
        rw [div_lt_iff₀ (by norm_num)]; linarith
      exact max_lt (by norm_num) (lt_of_le_of_lt (min_le_right _ _) hl)
    unfold restoredWeight smoothstep at h
    set x := clamp01 ((lead + 3) / 17)
    have hpos : 0 < 1 + 2 * x - 2 * x ^ 2 := by nlinarith
    nlinarith [mul_pos (by linarith : (0 : ℝ) < 1 / 2 - x) hpos]
  · intro h
    calc (1 : ℝ) / 2 = restoredWeight (11 / 2) := restoredWeight_midpoint.symm
      _ ≤ restoredWeight lead := restoredWeight_mono h

theorem full_at_fourteen {lead : ℝ} (h : 14 ≤ lead) : restoredWeight lead = 1 := by
  unfold restoredWeight clamp01 smoothstep
  have : 1 ≤ (lead + 3) / 17 := by rw [le_div_iff₀ (by norm_num)]; linarith
  rw [min_eq_left this, max_eq_right zero_le_one]
  norm_num

theorem ceiling_is_fully_restored : restoredWeight 18 = 1 := full_at_fourteen (by norm_num)

noncomputable def crossfade (w tape restored : ℝ) : ℝ := tape + w * (restored - tape)

theorem crossfade_between {w tape restored : ℝ} (h0 : 0 ≤ w) (h1 : w ≤ 1) :
    min tape restored ≤ crossfade w tape restored ∧ crossfade w tape restored ≤ max tape restored := by
  unfold crossfade
  rcases le_total tape restored with h | h
  · rw [min_eq_left h, max_eq_right h]
    constructor <;> nlinarith [mul_nonneg h0 (sub_nonneg.mpr h), mul_nonneg (sub_nonneg.mpr h1) (sub_nonneg.mpr h)]
  · rw [min_eq_right h, max_eq_left h]
    constructor <;> nlinarith [mul_nonneg h0 (sub_nonneg.mpr h), mul_nonneg (sub_nonneg.mpr h1) (sub_nonneg.mpr h)]

theorem crossfade_ends (tape restored : ℝ) :
    crossfade 0 tape restored = tape ∧ crossfade 1 tape restored = restored := by
  unfold crossfade
  constructor <;> ring

end Revival.Wave
