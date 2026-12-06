-- SPDX-License-Identifier: MIT
/-
  TerminalO1/CollisionSpace.lean
  Terminal-Agnostic, Host-Parametric Formal Model of macOS Global Hotkey Collision Spaces.
-/

namespace TerminalO1

/-- Candidate chords evaluated for global terminal visor registration across macOS backends. -/
inductive CandidateChord where
  | ctrl_semicolon       -- Ctrl + ;             (vk=41, nsFlags=262144, carbon=4096)
  | ctrl_quote           -- Ctrl + '             (vk=39, nsFlags=262144, carbon=4096)
  | ctrl_opt_grave       -- Ctrl + Opt + `       (vk=50, nsFlags=786432, carbon=6144)
  | ctrl_shift_semicolon -- Ctrl + Shift + ;     (vk=41, nsFlags=393216, carbon=4608)
  | ctrl_grave           -- Ctrl + `             (vk=50, nsFlags=262144, carbon=4096)
  | ctrl_shift_space     -- Ctrl + Shift + Space (vk=49, nsFlags=393216, carbon=4608)
  | opt_space            -- Opt + Space          (vk=49, nsFlags=524288, carbon=2048)
  | ctrl_backslash       -- Ctrl + \             (vk=42, nsFlags=262144, carbon=4096)
  | opt_grave            -- Opt + `              (vk=50, nsFlags=524288, carbon=2048)
  | ctrl_space           -- Ctrl + Space         (vk=49, nsFlags=262144, carbon=4096)
  | ctrl_opt_space       -- Ctrl + Opt + Space   (vk=49, nsFlags=786432, carbon=6144)
  | cmd_space            -- Cmd + Space          (vk=49, nsFlags=1048576, carbon=256)
  | cmd_grave            -- Cmd + `              (vk=50, nsFlags=1048576, carbon=256)
  | ctrl_letter_k        -- Ctrl + K             (vk=40, nsFlags=262144, carbon=4096)
  | f12_bare             -- F12                  (vk=111, nsFlags=0, carbon=0)
  deriving DecidableEq, Repr

/-- Parametric host terminal, application, and OS shortcut configuration vector.
    Fourteen of the 17 fields directly parameterize OS and foreground-app shortcut collisions
    in `hasSymbolicConflict`, `hasGlobalCarbonPeerConflict`, and `softCollisionCount`.
    The remaining three fields are retained intentionally for cross-layer host modeling:
    - `hasITerm2`: indicates availability of the native `iTerm2` backend (`iterm2NativeBackend`)
      alongside standalone `terminal-o1-daemon` backends;
    - `hasKeePassXCOr1P`: indicates presence of password managers asserting macOS
      `SecureEventInput` (`s.secureEventInput = true` in `Spec.lean`), motivating Tier-2 Carbon
      `RegisterEventHotKey` over Tier-3 `CGEventTap`;
    - `hasTmux`: indicates `tmux` multiplexer presence (`Ctrl + B` prefix is disjoint from all
      15 candidates and documents why `Ctrl + A`/`Ctrl + B` are excluded from `CandidateChord`). -/
structure HostEnv where
  hasITerm2            : Bool  -- Native iTerm2 backend availability
  hasWezTerm           : Bool  -- WezTerm QuickSelect (Ctrl + Shift + Space)
  hasGhostty           : Bool  -- Ghostty default Quick Terminal chord (Ctrl + `)
  hasVSCodeFamily      : Bool  -- VS Code / Cursor / VSCodium integrated terminal (Ctrl + `)
  hasZed               : Bool  -- Zed terminal panel (Ctrl + `)
  hasSublime           : Bool  -- Sublime Text console (Ctrl + `)
  hasXcode             : Bool  -- Xcode completion shortcut (Ctrl + Space)
  hasDAW               : Bool  -- DAW transport shortcut (Opt + Space)
  hasRaycastOrAlfred   : Bool  -- Launcher global Carbon hotkey (Opt + Space)
  hasWindowManager     : Bool  -- Tiling/window manager layout cycle (Ctrl + Opt + Space)
  hasKeePassXCOr1P     : Bool  -- Password manager asserting macOS SecureEventInput
  hasBrowsers          : Bool  -- Browser DevTools panel (F12)
  hasTmux              : Bool  -- Terminal multiplexer prefix context (Ctrl + B)
  symbolicCtrlSpace    : Bool  -- AppleSymbolicHotKeys #60 (Previous Input Source)
  symbolicCtrlOptSpace : Bool  -- AppleSymbolicHotKeys #61 (Next Input Source)
  symbolicCmdSpace     : Bool  -- AppleSymbolicHotKeys #64 (Spotlight Search)
  symbolicCmdGrave     : Bool  -- AppleSymbolicHotKeys #27 (Cycle App Windows)
  deriving DecidableEq, Repr

/-- macOS WindowServer Tier-1 Symbolic HotKey conflict (preempts RegisterEventHotKey). -/
def hasSymbolicConflict (h : HostEnv) : CandidateChord → Bool
  | .cmd_space      => h.symbolicCmdSpace
  | .ctrl_space     => h.symbolicCtrlSpace
  | .ctrl_opt_space => h.symbolicCtrlOptSpace
  | .cmd_grave      => h.symbolicCmdGrave
  | _               => false

/-- macOS Tier-2 Global Carbon peer conflict (`eventHotKeyExistsErr = -9878`). -/
def hasGlobalCarbonPeerConflict (h : HostEnv) : CandidateChord → Bool
  | .opt_space => h.hasRaycastOrAlfred
  | _          => false

/-- Hard collision: blocks O(1) invocation outright at the OS dispatch layer. -/
def hardCollision (h : HostEnv) (c : CandidateChord) : Bool :=
  hasSymbolicConflict h c || hasGlobalCarbonPeerConflict h c

def hardCollisionCount (h : HostEnv) (c : CandidateChord) : Nat :=
  (if hasSymbolicConflict h c then 1 else 0) +
  (if hasGlobalCarbonPeerConflict h c then 1 else 0)

/-- Standard ECMA-48 / VT100 / POSIX TTY `Ctrl + <byte>` C0 & `DEL` translation domain:
    - `0x40..0x5F` (`'@'` through `'_'`, including uppercase `'A'..'Z'` and `'['`, `'\\'`, `']'`, `'^'`, `'_'`) -> `0x00..0x1F`
    - `0x61..0x7A` (lowercase `'a'..'z'`, folded by terminals to `'A'..'Z'`) -> `0x01..0x1A`
    - `0x20` (`' '`, Space) -> `0x00` (`NUL`)
    - `0x3F` (`'?'`) -> `0x7F` (`DEL`)
    Punctuation bytes in `0x21..0x3E` (such as `';'` = `0x3B` and `'\''` = `0x27`) lie strictly
    outside this domain and produce no traditional 7-bit ASCII C0 control character. -/
def inTraditionalCtrlC0Domain (asciiByte : Nat) : Bool :=
  (0x40 ≤ asciiByte && asciiByte ≤ 0x5F) ||
  (0x61 ≤ asciiByte && asciiByte ≤ 0x7A) ||
  asciiByte == 0x20 ||
  asciiByte == 0x3F

/-- Unmodified US-ANSI base ASCII byte for single-modifier `Ctrl + <key>` candidates (`none` for
    multi-modifier chords, `Option`/`Command` chords, or non-ASCII function keys). -/
def ctrlBaseAsciiByte : CandidateChord → Option Nat
  | .ctrl_semicolon => some 0x3B
  | .ctrl_quote     => some 0x27
  | .ctrl_grave     => some 0x60
  | .ctrl_backslash => some 0x5C
  | .ctrl_space     => some 0x20
  | .ctrl_letter_k  => some 0x6B
  | _               => none

def isAsciiC0OrTTYSignal : CandidateChord → Bool
  | .ctrl_backslash => true
  | .ctrl_space     => true
  | .ctrl_letter_k  => true
  | _               => false

def isCocoaEmacsResponder : CandidateChord → Bool
  | .ctrl_letter_k => true
  | _              => false

def isMacOSOptDeadkeyOrUnicode : CandidateChord → Bool
  | .opt_space => true
  | .opt_grave => true
  | _          => false

def b2n (b : Bool) : Nat := if b then 1 else 0

/-- Host-parametric count of foreground/responder/TTY/terminal soft collisions. -/
def softCollisionCount (h : HostEnv) (c : CandidateChord) : Nat :=
  let universalSoft :=
    b2n (isAsciiC0OrTTYSignal c) +
    b2n (isCocoaEmacsResponder c) +
    b2n (isMacOSOptDeadkeyOrUnicode c)
  let appSpecific := match c with
    | .ctrl_grave       => b2n h.hasVSCodeFamily + b2n h.hasZed + b2n h.hasSublime + b2n h.hasGhostty
    | .ctrl_shift_space => b2n h.hasWezTerm
    | .ctrl_space       => b2n h.hasXcode
    | .opt_space        => b2n h.hasDAW
    | .f12_bare         => b2n h.hasBrowsers
    | .ctrl_opt_space   => b2n h.hasWindowManager
    | _                 => 0
  universalSoft + appSpecific

def ergonomicPenalty : CandidateChord → Nat
  | .ctrl_semicolon       => 1
  | .opt_space            => 1
  | .ctrl_space           => 1
  | .cmd_space            => 1
  | .cmd_grave            => 1
  | .ctrl_letter_k        => 1
  | .ctrl_quote           => 2
  | .ctrl_grave           => 2
  | .ctrl_backslash       => 2
  | .opt_grave            => 2
  | .ctrl_opt_grave       => 3
  | .ctrl_shift_semicolon => 3
  | .ctrl_shift_space     => 3
  | .ctrl_opt_space       => 3
  | .f12_bare             => 4

def totalCost (h : HostEnv) (c : CandidateChord) : Nat :=
  hardCollisionCount h c * 1000 + softCollisionCount h c * 10 + ergonomicPenalty c

/-- `;` (`0x3B`) and `'` (`0x27`) evade traditional `Ctrl` C0/`DEL` translation, whereas
    `\` (`0x5C`), `'K'` (`0x4B`), `'k'` (`0x6B`), `' '` (`0x20`), and `'?'` (`0x3F` -> `DEL`) map into it. -/
theorem semicolon_and_quote_evade_ascii_c0 :
    inTraditionalCtrlC0Domain 0x3B = false ∧
    inTraditionalCtrlC0Domain 0x27 = false ∧
    inTraditionalCtrlC0Domain 0x5C = true ∧
    inTraditionalCtrlC0Domain 0x4B = true ∧
    inTraditionalCtrlC0Domain 0x6B = true ∧
    inTraditionalCtrlC0Domain 0x20 = true ∧
    inTraditionalCtrlC0Domain 0x3F = true := by
  decide

/-- Every candidate chord's `isAsciiC0OrTTYSignal` classification agrees exactly with
    `inTraditionalCtrlC0Domain` applied to its unmodified `Ctrl` base ASCII byte. -/
theorem ascii_c0_matches_ctrl_domain (c : CandidateChord) :
    isAsciiC0OrTTYSignal c =
      match ctrlBaseAsciiByte c with
      | some b => inTraditionalCtrlC0Domain b
      | none   => false := by
  cases c <;> decide

/-- Across ALL `2^17` possible `HostEnv` states, `Ctrl + ;` has 0 hard and 0 soft collisions. -/
theorem ctrl_semicolon_universal_zero_collision (h : HostEnv) :
    hardCollision h .ctrl_semicolon = false ∧
    softCollisionCount h .ctrl_semicolon = 0 ∧
    totalCost h .ctrl_semicolon = 1 := by
  simp [hardCollision, hardCollisionCount, hasSymbolicConflict, hasGlobalCarbonPeerConflict,
        softCollisionCount, isAsciiC0OrTTYSignal, isCocoaEmacsResponder,
        isMacOSOptDeadkeyOrUnicode, b2n, totalCost, ergonomicPenalty]

/-- Across ALL `2^17` possible `HostEnv` states, secondary chord `Ctrl + '` also has 0 hard and 0 soft collisions. -/
theorem ctrl_quote_universal_zero_collision (h : HostEnv) :
    hardCollision h .ctrl_quote = false ∧
    softCollisionCount h .ctrl_quote = 0 ∧
    totalCost h .ctrl_quote = 2 := by
  simp [hardCollision, hardCollisionCount, hasSymbolicConflict, hasGlobalCarbonPeerConflict,
        softCollisionCount, isAsciiC0OrTTYSignal, isCocoaEmacsResponder,
        isMacOSOptDeadkeyOrUnicode, b2n, totalCost, ergonomicPenalty]

theorem ergonomicPenalty_pos (c : CandidateChord) : 1 ≤ ergonomicPenalty c := by
  cases c <;> decide

theorem ctrl_semicolon_globally_optimal (h : HostEnv) (c : CandidateChord) :
    totalCost h .ctrl_semicolon ≤ totalCost h c := by
  have h0 : totalCost h .ctrl_semicolon = 1 := (ctrl_semicolon_universal_zero_collision h).2.2
  rw [h0]
  have he : 1 ≤ ergonomicPenalty c := ergonomicPenalty_pos c
  unfold totalCost
  omega

theorem ctrl_semicolon_strictly_unique_under_macos_defaults
    (h : HostEnv)
    (hSpot : h.symbolicCmdSpace = true)
    (hCycle : h.symbolicCmdGrave = true)
    (c : CandidateChord)
    (hne : c ≠ .ctrl_semicolon) :
    totalCost h .ctrl_semicolon < totalCost h c := by
  have h0 : totalCost h .ctrl_semicolon = 1 := (ctrl_semicolon_universal_zero_collision h).2.2
  rw [h0]
  cases c <;>
    simp_all [totalCost, hardCollisionCount, hasSymbolicConflict, hasGlobalCarbonPeerConflict,
              softCollisionCount, isAsciiC0OrTTYSignal, isCocoaEmacsResponder,
              isMacOSOptDeadkeyOrUnicode, b2n, ergonomicPenalty] <;>
    omega

/-- `Ctrl + Shift + Space` collides with WezTerm's QuickSelect iff WezTerm is installed. -/
theorem ctrl_shift_space_collides_iff_wezterm (h : HostEnv) :
    softCollisionCount h .ctrl_shift_space = 1 ↔ h.hasWezTerm = true := by
  cases h with
  | mk _ w _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ =>
    cases w <;>
      simp [softCollisionCount, isAsciiC0OrTTYSignal, isCocoaEmacsResponder,
            isMacOSOptDeadkeyOrUnicode, b2n]

end TerminalO1
