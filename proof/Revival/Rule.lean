namespace Revival

structure Candidate where
  name : String
  bassline : Nat
  vocals : Nat
  lufs : Int
  truePeak : Int
  maxGainReduction : Int
  contourSung : Int
  medianR : Int
deriving Repr, DecidableEq

def passesGates (c : Candidate) : Bool :=
  (c.lufs + 1600).natAbs ≤ 10 && c.truePeak ≤ -100 && c.maxGainReduction ≤ 100

def bassDistance (cooper : Int) (c : Candidate) : Nat :=
  (c.medianR - cooper).natAbs

inductive Finding where
  | verified (choice : Nat) (margin : Nat)
  | preference (leader : Nat) (margin : Nat)
deriving Repr, DecidableEq

def pairFor (cs : List Candidate) (bassline vocals : Nat) : Option Candidate :=
  cs.find? fun c => c.bassline == bassline && c.vocals == vocals

def vocalMargins (cs : List Candidate) : List (Nat × Int) :=
  [0, 3, 6].filterMap fun b =>
    match pairFor cs b 5, pairFor cs b 2 with
    | some hot, some low => some (if low.contourSung < hot.contourSung then 2 else 5, (hot.contourSung - low.contourSung).natAbs)
    | _, _ => none

def vocalFinding (cs : List Candidate) : Option Finding :=
  match vocalMargins cs with
  | [] => none
  | (v, m) :: rest =>
    let margin := rest.foldl (fun acc p => min acc p.2) m
    if rest.all (fun p => p.1 == v) && margin ≥ 50 then some (.verified v margin.toNat)
    else some (.preference v margin.toNat)

def closest (cooper : Int) : List Candidate → Option Candidate
  | [] => none
  | c :: rest =>
    match closest cooper rest with
    | none => some c
    | some best => if bassDistance cooper c ≤ bassDistance cooper best then some c else some best

def bassFinding (cooper : Int) (cs : List Candidate) (vocals : Nat) : Option Finding :=
  let pool := cs.filter (fun c => c.vocals == vocals)
  match closest cooper pool with
  | none => none
  | some best =>
    let others := pool.filter (fun c => c.bassline != best.bassline)
    let gap := others.foldl (fun acc c => min acc (bassDistance cooper c - bassDistance cooper best)) 1000000
    if gap ≥ 100 then some (.verified best.bassline gap) else some (.preference best.bassline gap)

theorem closest_cons_ne_none (cooper : Int) (x : Candidate) (rest : List Candidate) : closest cooper (x :: rest) ≠ none := by
  simp only [closest]
  split
  · simp
  · split <;> simp

theorem closest_mem (cooper : Int) : ∀ (cs : List Candidate) (c : Candidate), closest cooper cs = some c → c ∈ cs := by
  intro cs
  induction cs with
  | nil => intro c h; simp [closest] at h
  | cons x rest ih =>
    intro c h
    simp only [closest] at h
    split at h
    · cases h; exact List.mem_cons_self
    · rename_i best hb
      split at h
      · cases h; exact List.mem_cons_self
      · cases h; exact List.mem_cons_of_mem _ (ih _ hb)

theorem closest_le (cooper : Int) : ∀ (cs : List Candidate) (c : Candidate), closest cooper cs = some c →
    ∀ d ∈ cs, bassDistance cooper c ≤ bassDistance cooper d := by
  intro cs
  induction cs with
  | nil => intro c h; simp [closest] at h
  | cons x rest ih =>
    intro c h d hd
    simp only [closest] at h
    split at h
    · rename_i hnone
      cases h
      rcases List.mem_cons.mp hd with rfl | hd
      · exact Nat.le_refl _
      · cases rest with
        | nil => simp at hd
        | cons y ys => exact absurd hnone (closest_cons_ne_none cooper y ys)
    · rename_i best hb
      have hbest := ih best hb
      split at h
      · rename_i hle
        cases h
        rcases List.mem_cons.mp hd with rfl | hd
        · exact Nat.le_refl _
        · exact Nat.le_trans hle (hbest d hd)
      · rename_i hlt
        cases h
        rcases List.mem_cons.mp hd with rfl | hd
        · exact Nat.le_of_lt (Nat.lt_of_not_le hlt)
        · exact hbest d hd

end Revival
