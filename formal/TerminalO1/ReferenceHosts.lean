-- SPDX-License-Identifier: MIT
/-
  TerminalO1/ReferenceHosts.lean
  Static, Workstation-Independent Reference Host Environments for Reproducible Proofs.

  Defines two synthetic reference points in the `2^17` `HostEnv` lattice without
  recording machine-local `/Applications` inventories or personal tool versions:
  1. `canonicalDevHost`: Full-stack macOS developer workstation (multiple terminal
     emulators, VS Code family / Zed / Sublime / Xcode editors, DAW, password manager
     with `SecureEventInput`, browsers, `tmux`, and standard macOS Symbolic HotKeys).
  2. `minimalMacHost`: Clean out-of-the-box macOS installation (Safari + default
     macOS Symbolic HotKeys, zero third-party developer applications).
-/
import TerminalO1.CollisionSpace

namespace TerminalO1

/-- Synthetic full-stack macOS developer reference host with common editors, terminals,
    DAW, password manager (`SecureEventInput`), browsers, `tmux`, and macOS default hotkeys. -/
def canonicalDevHost : HostEnv := {
  hasITerm2            := true
  hasWezTerm           := true
  hasGhostty           := true
  hasVSCodeFamily      := true
  hasZed               := true
  hasSublime           := true
  hasXcode             := true
  hasDAW               := true
  hasRaycastOrAlfred   := false
  hasWindowManager     := false
  hasKeePassXCOr1P     := true
  hasBrowsers          := true
  hasTmux              := true
  symbolicCtrlSpace    := true
  symbolicCtrlOptSpace := true
  symbolicCmdSpace     := true
  symbolicCmdGrave     := true
}

/-- Clean stock macOS reference host with only default browser and macOS Symbolic HotKeys. -/
def minimalMacHost : HostEnv := {
  hasITerm2            := false
  hasWezTerm           := false
  hasGhostty           := false
  hasVSCodeFamily      := false
  hasZed               := false
  hasSublime           := false
  hasXcode             := false
  hasDAW               := false
  hasRaycastOrAlfred   := false
  hasWindowManager     := false
  hasKeePassXCOr1P     := false
  hasBrowsers          := true
  hasTmux              := false
  symbolicCtrlSpace    := true
  symbolicCtrlOptSpace := true
  symbolicCmdSpace     := true
  symbolicCmdGrave     := true
}

/-- On `canonicalDevHost`, `Ctrl + ;` has strictly zero hard and zero soft collisions. -/
theorem canonicalDevHost_ctrl_semicolon_zero_collisions :
    hardCollision canonicalDevHost .ctrl_semicolon = false ∧
    softCollisionCount canonicalDevHost .ctrl_semicolon = 0 := by
  decide

/-- On `canonicalDevHost`, `Ctrl + Shift + Space` collides with WezTerm's built-in QuickSelect. -/
theorem canonicalDevHost_ctrl_shift_space_collides_wezterm :
    softCollisionCount canonicalDevHost .ctrl_shift_space = 1 := by
  decide

/-- On `canonicalDevHost`, `Ctrl + `` ` `` suffers 4 foreground editor/terminal collisions. -/
theorem canonicalDevHost_ctrl_grave_collides :
    softCollisionCount canonicalDevHost .ctrl_grave = 4 := by
  decide

/-- On `canonicalDevHost`, `Ctrl + ;` achieves minimal total cost across all 15 candidates. -/
theorem canonicalDevHost_ctrl_semicolon_optimal :
    ∀ c : CandidateChord,
      totalCost canonicalDevHost .ctrl_semicolon ≤ totalCost canonicalDevHost c := by
  intro c
  cases c <;> decide

/-- On `canonicalDevHost`, `Ctrl + ;` is the STRICTLY unique minimum-cost chord (`cost = 1`). -/
theorem canonicalDevHost_ctrl_semicolon_strictly_optimal
    (c : CandidateChord)
    (hne : c ≠ .ctrl_semicolon) :
    totalCost canonicalDevHost .ctrl_semicolon < totalCost canonicalDevHost c := by
  cases c <;> first | contradiction | decide

/-- On `minimalMacHost`, `Ctrl + ;` also has zero collisions and is strictly unique (`cost = 1`). -/
theorem minimalMacHost_ctrl_semicolon_zero_collisions :
    hardCollision minimalMacHost .ctrl_semicolon = false ∧
    softCollisionCount minimalMacHost .ctrl_semicolon = 0 := by
  decide

theorem minimalMacHost_ctrl_semicolon_strictly_optimal
    (c : CandidateChord)
    (hne : c ≠ .ctrl_semicolon) :
    totalCost minimalMacHost .ctrl_semicolon < totalCost minimalMacHost c := by
  cases c <;> first | contradiction | decide

end TerminalO1
