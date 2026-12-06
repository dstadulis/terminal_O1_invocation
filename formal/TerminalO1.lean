-- SPDX-License-Identifier: MIT
/-
  TerminalO1.lean
  Root module uniting:
  - `TerminalO1.CollisionSpace`: Host-parametric shortcut collision space & ASCII C0 blind spot
  - `TerminalO1.ReferenceHosts`: Static, workstation-independent reference host environments
  - `TerminalO1.Spec`: Terminal-agnostic O(1) Quick Terminal state machine & contracts
  - `TerminalO1.Backends`: Comparative formal proofs across iTerm2, WezTerm, Ghostty, & `--backend app`
-/
import TerminalO1.CollisionSpace
import TerminalO1.ReferenceHosts
import TerminalO1.Spec
import TerminalO1.Backends

namespace TerminalO1

/-- End-to-end multi-backend theorem instantiated on `canonicalDevHost`:
    1. `Ctrl + ;` achieves the STRICTLY unique minimal collision cost across all 15 candidate chords (`cost = 1`),
    2. `iterm2NativeBackend` satisfies full `SatisfiesUniversalFullScreenO1` on `canonicalDevHost`,
    3. `weztermCarbonBridgeBackend` (`terminal-o1-daemon` + `wezterm-quick.lua`) satisfies
       `SatisfiesSameDesktopAndSecureO1` out of the box and `SatisfiesDesktopAndSecureO1` when
       assigned to macOS *All Desktops*, AND
    4. Stock `WezTerm` cannot be invoked globally when unfocused. -/
theorem canonicalDevHost_multi_terminal_o1_summary :
    (∀ c : CandidateChord, c ≠ .ctrl_semicolon →
      totalCost canonicalDevHost .ctrl_semicolon < totalCost canonicalDevHost c) ∧
    SatisfiesUniversalFullScreenO1 canonicalDevHost (iterm2NativeBackend .ctrl_semicolon false) ∧
    SatisfiesSameDesktopAndSecureO1 canonicalDevHost (weztermCarbonBridgeBackend .ctrl_semicolon false false) ∧
    SatisfiesDesktopAndSecureO1 canonicalDevHost (weztermCarbonBridgeBackend .ctrl_semicolon false true) ∧
    (∀ s : MacState, s.focus ≠ .quickTerminalVisor →
      (stepTerminalHotkey weztermStockBackend s).1.focus ≠ .quickTerminalVisor) := by
  refine ⟨canonicalDevHost_ctrl_semicolon_strictly_optimal,
          iterm2_satisfies_universal_fullscreen_o1 canonicalDevHost false,
          wezterm_bridge_satisfies_same_desktop_and_secure_o1 canonicalDevHost false,
          wezterm_bridge_all_desktops_satisfies_desktop_and_secure_o1 canonicalDevHost false,
          wezterm_stock_cannot_invoke_when_unfocused⟩

end TerminalO1
