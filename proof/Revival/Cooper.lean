namespace Revival.Cooper

structure Arm where
  name : String
  level : List Int
  depth : List Int
deriving Repr, DecidableEq

def leeHighsEQ : Arm :=
  { name := "Lee highs EQ", level := [-92, -81, -124, -234], depth := [167, 164, 155, 148] }

def cooperSplice : Arm :=
  { name := "Cooper splice", level := [-80, -82, -136, -246], depth := [145, 161, 165, 139] }

def musicBands : Nat := 3

def levelMatched (a b : Arm) (tolerance : Nat) : Bool :=
  ((a.level.zip b.level).take musicBands).all fun p => (p.1 - p.2).natAbs ≤ tolerance

def clearWin (challenger control : Arm) (margin : Int) : Bool :=
  ((challenger.depth.zip control.depth).take musicBands).all fun p => p.1 ≥ p.2 + margin

theorem arms_level_matched_within_1_2_dB : levelMatched leeHighsEQ cooperSplice 12 = true := by decide

theorem splice_is_not_a_clear_win : clearWin cooperSplice leeHighsEQ 10 = false := by decide

theorem splice_does_not_win_even_by_zero : clearWin cooperSplice leeHighsEQ 0 = false := by decide

theorem control_is_not_a_clear_win_either : clearWin leeHighsEQ cooperSplice 10 = false := by decide

theorem splice_loses_2_2_dB_at_4_to_5_kHz :
    leeHighsEQ.depth.head? = some 167 ∧ cooperSplice.depth.head? = some 145 := by decide

end Revival.Cooper
