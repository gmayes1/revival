namespace Revival.Plan

def picksOrFallback (picks : List Rat) (fallback : Rat) : List Rat :=
  if picks.isEmpty then [fallback] else picks

theorem always_restores (picks : List Rat) (fallback : Rat) :
    picksOrFallback picks fallback ≠ [] := by
  unfold picksOrFallback
  split <;> simp_all

theorem insertion_keeps_restorations (picks : List Rat) (i : Nat) (phrase : Rat) (h : picks ≠ []) :
    picks.insertIdx i phrase ≠ [] := by
  intro hnil
  have hlen := congrArg List.length hnil
  rw [List.length_insertIdx] at hlen
  have : 0 < picks.length := List.length_pos_iff.mpr h
  split at hlen <;> simp_all

def tapeStarts (start : Rat → Rat → Rat) (hits : List Rat) : List Rat :=
  List.zipWith start hits.dropLast (hits.drop 1)

theorem one_fewer_tape_start (start : Rat → Rat → Rat) (hits : List Rat) :
    (tapeStarts start hits).length = hits.length - 1 := by
  simp [tapeStarts]

def collapseEnd (stop seconds : Rat) : Rat := min stop seconds - 3 / 20

def explodeStart (bar start collapse : Rat) : Rat := min bar (max start (collapse - 14 / 5))

theorem camera_moves_forward {bar start stop seconds : Rat} (hstart : 0 ≤ start)
    (hbar : start + 1 < bar) (hroom : start + 3 / 20 < min stop seconds) :
    0 ≤ explodeStart bar start (collapseEnd stop seconds)
      ∧ explodeStart bar start (collapseEnd stop seconds) < collapseEnd stop seconds
      ∧ collapseEnd stop seconds < seconds := by
  unfold explodeStart collapseEnd
  grind

theorem opens_inside_its_stretch {bar start collapse : Rat} (hbar : start + 1 < bar) :
    start ≤ explodeStart bar start collapse := by
  unfold explodeStart
  grind

theorem unclamped_when_there_is_room {bar start collapse : Rat} (h : bar + 14 / 5 ≤ collapse) :
    explodeStart bar start collapse = bar := by
  unfold explodeStart
  grind

end Revival.Plan
