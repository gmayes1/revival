namespace Revival.Phrase

def phrases : List Nat :=
  [0, 163, 552, 745, 931, 1313, 1688, 1877, 2249, 2433, 2974, 3517, 4058, 4595, 5108, 5651, 6185,
   6718, 7250, 7814, 8362, 8920, 9458, 9990, 10528, 11062]

def sections : List Nat := [0, 552, 2433, 5651, 6718, 7814, 8920, 9990, 11062]

def bars : List Nat :=
  [163, 355, 552, 745, 931, 1124, 1313, 1498, 1688, 1877, 2062, 2249, 2433, 2701, 2974, 3247, 3517,
   3789, 4058, 4329, 4595, 4836, 5108, 5378, 5651, 5920, 6185, 6452, 6718, 6984, 7250, 7517, 7814,
   8088, 8362, 8637, 8920, 9192, 9458, 9725, 9990, 10259, 10528, 10795, 11062, 11373, 11685]

def restorations : List Nat := [552, 2433, 4058, 5651, 6718, 7814, 8920, 9990, 11063]

def tapeReturns : List Nat := [2062, 3517, 5108, 6452, 7517, 8637, 9725, 10795]

def near (xs : List Nat) (t : Nat) : Bool := xs.any fun x => x ≤ t + 2 && t ≤ x + 2

theorem every_restoration_starts_a_phrase : restorations.all (near phrases) = true := by decide

theorem all_but_one_restoration_starts_a_section :
    restorations.filter (fun t => !near sections t) = [4058] := by decide

theorem tape_returns_at_phrase_starts : tapeReturns.filter (near phrases) = [3517, 5108] := by decide

def phraseBefore (t : Nat) : Nat := (phrases.filter (· + 2 < t)).getLast?.getD 0

theorem phrase_before_each_later_restoration :
    (restorations.drop 1).map phraseBefore = [2249, 3517, 5108, 6185, 7250, 8362, 9458, 10528] := by decide

def phraseTapeReturns : List Nat := [2249, 3517, 5108, 6185, 7250, 8362, 9458, 10528]

theorem new_tape_returns_all_start_phrases : phraseTapeReturns.all (near phrases) = true := by decide

theorem new_tape_returns_are_the_phrase_before_each_restoration :
    phraseTapeReturns = (restorations.drop 1).map phraseBefore := by decide

def tapeShare (opening : Nat) (returns restores : List Nat) : Nat :=
  opening + ((returns.zip restores).map fun p => p.2 - p.1).foldl (· + ·) 0

theorem tape_plays_45_42_of_120_seconds :
    tapeShare 552 phraseTapeReturns (restorations.drop 1) = 4542 := by decide

theorem old_tape_plays_33_86_of_120_seconds :
    tapeShare 552 tapeReturns (restorations.drop 1) = 3386 := by decide

end Revival.Phrase
