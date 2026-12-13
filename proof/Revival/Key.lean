namespace Revival.Key

def chroma : List Nat := [69, 77, 103, 76, 133, 57, 82, 61, 103, 90, 58, 91]

def bass : List Nat := [7, 41, 116, 9, 444, 3, 20, 32, 7, 295, 3, 22]

def pc (v : List Nat) (k : Nat) : Nat := v.getD (k % 12) 0

def majorSteps : List Nat := [0, 2, 4, 5, 7, 9, 11]

def collection (root : Nat) : List Nat := majorSteps.map fun s => (root + s) % 12

def mixolydian (tonic : Nat) : List Nat := [0, 2, 4, 5, 7, 9, 10].map fun s => (tonic + s) % 12

def inScale (v : List Nat) (scale : List Nat) : Nat := (scale.map (pc v)).foldl (· + ·) 0

def bestRoot (v : List Nat) : Nat :=
  (List.range 12).foldl (fun best r => if inScale v (collection r) > inScale v (collection best) then r else best) 0

theorem e_mixolydian_is_the_a_major_collection :
    ((mixolydian 4).all (· ∈ collection 9) && (collection 9).all (· ∈ mixolydian 4)) = true := by decide +kernel

theorem best_collection_is_a_major_notes : bestRoot chroma = 9 := by decide +kernel

theorem collection_scores :
    inScale chroma (collection 9) = 679 ∧ inScale chroma (collection 4) = 652 ∧ inScale chroma (collection 2) = 637 := by decide +kernel

theorem collection_margin_is_small :
    inScale chroma (collection 9) - inScale chroma (collection 4) = 27 := by decide +kernel

theorem bass_centres_on_e : (List.range 12).all (fun k => pc bass k ≤ pc bass 4) = true := by decide +kernel

theorem bass_roots_e_a_d_carry_most_weight : pc bass 4 + pc bass 9 + pc bass 2 = 855 := by decide +kernel

theorem bass_plays_flat_seven_not_leading_tone : pc bass 2 > 12 * pc bass 3 := by decide +kernel

theorem chroma_prefers_g_sharp_and_d :
    pc chroma 8 > pc chroma 7 ∧ pc chroma 2 > pc chroma 3 := by decide +kernel

end Revival.Key
