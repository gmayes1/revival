import Mathlib

namespace Revival.Theory

theorem speed_change_keeps_intervals {c f g : ℝ} (hc : c ≠ 0) :
    (c * f) / (c * g) = f / g := mul_div_mul_left f g hc

noncomputable def cents (r : ℝ) : ℝ := 1200 * Real.logb 2 r

theorem speed_change_keeps_cents {c f g : ℝ} (hc : 0 < c) :
    cents ((c * f) / (c * g)) = cents (f / g) := by
  rw [speed_change_keeps_intervals hc.ne']

def pitchClass : String → Option (Fin 12)
  | "C" => some 0 | "D" => some 2 | "E" => some 4 | "F" => some 5 | "F#" => some 6
  | "G" => some 7 | "A" => some 9 | "B" => some 11 | _ => none

def mixolydian (tonic : Fin 12) : List (Fin 12) := [0, 2, 4, 5, 7, 9, 10].map (· + tonic)

def trackedBassClasses : List String := ["A", "E", "D", "B", "G"]

theorem bass_line_in_A_mixolydian :
    trackedBassClasses.all (fun n => (pitchClass n).any (· ∈ mixolydian 9)) = true := by decide

theorem bass_line_not_in_A_major :
    trackedBassClasses.all (fun n => (pitchClass n).any (· ∈ [9, 11, 1, 2, 4, 6, 8].map (fun k : Fin 12 => k))) = false := by decide

end Revival.Theory
