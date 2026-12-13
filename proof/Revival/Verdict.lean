import Revival.Data

namespace Revival

def setting (c : Candidate) : Nat × Nat := (c.bassline, c.vocals)

theorem strict_gates_leave_one :
    (candidates.filter passesGates).map setting = [(6, 2)] := by decide

theorem loudness_misses_are_small :
    candidates.all (fun c => (c.lufs + 1600).natAbs ≤ 17) = true := by decide

theorem vocals_plus2_verified :
    vocalFinding candidates = some (.verified 2 62) := by decide

theorem vocals_plus2_wins_at_every_bass_level :
    vocalMargins candidates = [(2, 71), (2, 68), (2, 62)] := by decide

theorem no_bass_line_verified_at_vocals_plus2 :
    bassFinding cooperMedianR candidates 2 = some (.verified 0 112) := by decide

theorem no_bass_line_verified_at_vocals_plus5 :
    bassFinding cooperMedianR candidates 5 = some (.verified 0 145) := by decide

theorem every_candidate_further_from_cooper_than_tape :
    candidates.all (fun c => bassDistance cooperMedianR c > (tapeMedianR - cooperMedianR).natAbs) = true := by decide

theorem chosen_is_closest (c : Candidate) (h : closest cooperMedianR (candidates.filter (·.vocals == 2)) = some c) :
    ∀ d ∈ candidates.filter (·.vocals == 2), bassDistance cooperMedianR c ≤ bassDistance cooperMedianR d :=
  closest_le cooperMedianR _ c h

end Revival
