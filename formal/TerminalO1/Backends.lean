-- SPDX-License-Identifier: MIT
/-
  TerminalO1/Backends.lean
  Formal Assessment & Proofs Across Concrete Terminal Backends:
    1. `iterm2NativeBackend`          — Native Dedicated Hotkey Window (`iTerm2`)
    2. `ghosttyNativeBackend`         — Native Quick Terminal (`Ghostty` `global:` EventTap)
    3. `weztermStockBackend`          — Stock `WezTerm` (no global hotkey listener)
    4. `weztermCarbonBridgeBackend`   — `WezTerm` + `terminal-o1-daemon` + `wezterm-quick.lua`
    5. `weztermPatchedNSPanelBackend` — `WezTerm` + Carbon Bridge + upstream `.fullScreenAuxiliary`
    6. `genericAppBundleBackend`      — `terminal-o1-daemon --backend app` (`Alacritty`, `kitty`, etc.)
-/
import TerminalO1.Spec

namespace TerminalO1

/-- 1. Native `iTerm2` Dedicated Hotkey Window (`backends/iterm2/iterm2-quick-terminal.json`). -/
def iterm2NativeBackend (c : CandidateChord := .ctrl_semicolon) (acc : Bool := false) :
    TerminalBackendSpec := {
  name                   := "iTerm2 (Native Dedicated Hotkey Window)"
  listener               := .carbonHotKey c
  compositing            := .fullScreenAuxiliaryPanel
  joinsAllDesktopSpaces  := true
  tracksCursorScreen     := true
  zeroAnimReveal         := true
  autoHideOnFocusLoss    := true
  isolatedFromRegular    := true
  preservesSessionOnHide := true
  listenerResident       := true
  accessibilityGranted   := acc
}

/-- 2. Native `Ghostty` Quick Terminal (`keybind = global:...=toggle_quick_terminal`). -/
def ghosttyNativeBackend (c : CandidateChord := .ctrl_semicolon) (acc : Bool := true) :
    TerminalBackendSpec := {
  name                   := "Ghostty (Native Quick Terminal)"
  listener               := .eventTap c
  compositing            := .fullScreenAuxiliaryPanel
  joinsAllDesktopSpaces  := true
  tracksCursorScreen     := true
  zeroAnimReveal         := true
  autoHideOnFocusLoss    := true
  isolatedFromRegular    := true
  preservesSessionOnHide := true
  listenerResident       := true
  accessibilityGranted   := acc
}

/-- 3. Stock unmodified `WezTerm` (`nm -u wezterm-gui` confirms zero global hotkey symbols). -/
def weztermStockBackend : TerminalBackendSpec := {
  name                   := "WezTerm (Stock Out-of-the-Box)"
  listener               := .none
  compositing            := .desktopSpacesSwoosh
  joinsAllDesktopSpaces  := false
  tracksCursorScreen     := false
  zeroAnimReveal         := true
  autoHideOnFocusLoss    := false
  isolatedFromRegular    := false
  preservesSessionOnHide := false
  listenerResident       := true
  accessibilityGranted   := false
}

/-- 4. Implemented `WezTerm` O(1) Carbon Bridge (`terminal-o1-daemon` +
       `backends/wezterm/wezterm-quick.lua` with `--always-new-process --class`).
       `allDesktops = false` models stock `wezterm-gui` (`NSWindowCollectionBehaviorDefault`);
       `allDesktops = true` models assigning the visor to macOS Dock *Options -> All Desktops*. -/
def weztermCarbonBridgeBackend
    (c : CandidateChord := .ctrl_semicolon)
    (acc : Bool := false)
    (allDesktops : Bool := false) : TerminalBackendSpec := {
  name                   := "WezTerm + terminal-o1-daemon Carbon Bridge"
  listener               := .carbonHotKey c
  compositing            := .desktopSpacesSwoosh
  joinsAllDesktopSpaces  := allDesktops
  tracksCursorScreen     := true
  zeroAnimReveal         := true
  autoHideOnFocusLoss    := true
  isolatedFromRegular    := true
  preservesSessionOnHide := true
  listenerResident       := true
  accessibilityGranted   := acc
}

/-- 5. `WezTerm` Carbon Bridge + upstream `NSWindowCollectionBehaviorCanJoinAllSpaces |
       NSWindowCollectionBehaviorFullScreenAuxiliary`. -/
def weztermPatchedNSPanelBackend (c : CandidateChord := .ctrl_semicolon) (acc : Bool := false) :
    TerminalBackendSpec :=
  { weztermCarbonBridgeBackend c acc true with
      name := "WezTerm + Carbon Bridge + NSPanel FullScreenAuxiliary"
      compositing := .fullScreenAuxiliaryPanel }

/-- 6. Generic macOS `.app` terminal (`Alacritty`, `kitty`, `Terminal.app`) supervised via
       `terminal-o1-daemon --backend app --bundle-id <id>`: uses whole-bundle hide/unhide,
       so `isolatedFromRegular = false`. -/
def genericAppBundleBackend
    (c : CandidateChord := .ctrl_semicolon)
    (acc : Bool := false)
    (allDesktops : Bool := false) : TerminalBackendSpec := {
  name                   := "Generic .app Bundle + terminal-o1-daemon (--backend app)"
  listener               := .carbonHotKey c
  compositing            := .desktopSpacesSwoosh
  joinsAllDesktopSpaces  := allDesktops
  tracksCursorScreen     := false
  zeroAnimReveal         := true
  autoHideOnFocusLoss    := true
  isolatedFromRegular    := false
  preservesSessionOnHide := true
  listenerResident       := true
  accessibilityGranted   := acc
}

/-! ### Formal Assessment of Stock WezTerm, Carbon Bridge, iTerm2, Ghostty, & `--backend app` -/

/-- **Theorem 1 (`wezterm_stock_cannot_invoke_when_unfocused`):**
    Stock `WezTerm` has `listener = .none`; therefore, from ANY non-visor focus state `s`,
    pressing any shortcut leaves focus unchanged (`focus ≠ .quickTerminalVisor`). -/
theorem wezterm_stock_cannot_invoke_when_unfocused
    (s : MacState)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    (stepTerminalHotkey weztermStockBackend s).1.focus ≠ .quickTerminalVisor := by
  have hNo : listenerReceivesEvent weztermStockBackend s = false := by
    cases s.boundary <;> simp [listenerReceivesEvent, weztermStockBackend]
  simp [stepTerminalHotkey, hNo, hNotVisor]

/-- **Theorem 2a (`wezterm_bridge_satisfies_same_desktop_and_secure_o1`):**
    Out-of-the-box (`allDesktops = false`, zero Accessibility), `weztermCarbonBridgeBackend`
    satisfies `SatisfiesSameDesktopAndSecureO1` on every `host : HostEnv`. -/
theorem wezterm_bridge_satisfies_same_desktop_and_secure_o1 (host : HostEnv) (acc : Bool) :
    SatisfiesSameDesktopAndSecureO1 host (weztermCarbonBridgeBackend .ctrl_semicolon acc false) := by
  intro s spaceId hHost hSess hDesk hVisorDesk hNotVisor
  have hNoHard : hardCollision s.host .ctrl_semicolon = false := by
    rw [hHost]
    exact (ctrl_semicolon_universal_zero_collision host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
        visorHomeDesktop, triggerKeystrokeCount, hSess, hNoHard, hFocusNe, hDesk, hVisorDesk]

/-- **Theorem 2b (`wezterm_bridge_all_desktops_satisfies_desktop_and_secure_o1`):**
    With macOS Dock *Options -> Assign To -> All Desktops* (`allDesktops = true`),
    `weztermCarbonBridgeBackend` satisfies full `SatisfiesDesktopAndSecureO1` across
    arbitrary Mission Control Desktop Spaces with zero Space switches. -/
theorem wezterm_bridge_all_desktops_satisfies_desktop_and_secure_o1 (host : HostEnv) (acc : Bool) :
    SatisfiesDesktopAndSecureO1 host (weztermCarbonBridgeBackend .ctrl_semicolon acc true) := by
  intro s spaceId hHost hSess hDesk hNotVisor
  have hNoHard : hardCollision s.host .ctrl_semicolon = false := by
    rw [hHost]
    exact (ctrl_semicolon_universal_zero_collision host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
        triggerKeystrokeCount, hSess, hNoHard, hFocusNe, hDesk]

/-- **Theorem 2c (`wezterm_bridge_cross_desktop_switches_space`):**
    Because stock `wezterm-gui` omits `setCollectionBehavior:` (`allDesktops = false`),
    unhiding a warm visor living on `.desktop visorId` while focused on `.desktop activeId`
    (`visorId ≠ activeId`) still summons `.quickTerminalVisor` in `k = 1` chord, via a
    Mission Control Space switch to `.desktop visorId` (`spaceSwitchOccurred = true`). -/
theorem wezterm_bridge_cross_desktop_switches_space
    (s : MacState)
    (activeId visorId : Nat)
    (hSess : s.boundary = .normalUserSession)
    (hDesk : s.activeSpace = .desktop activeId)
    (hVisorDesk : s.visorSpace = .desktop visorId)
    (hDiff : visorId ≠ activeId)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    let (s', m) := stepTerminalHotkey (weztermCarbonBridgeBackend .ctrl_semicolon false false) s
    m.keystrokesIssued = 1 ∧
    s'.focus = .quickTerminalVisor ∧
    s'.activeSpace = .desktop visorId ∧
    m.spaceSwitchOccurred = true := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  have hSpaceNe : (SpaceKind.desktop visorId != SpaceKind.desktop activeId) = true := by
    simp [bne_iff_ne, hDiff]
  simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
        visorHomeDesktop, triggerKeystrokeCount, hSess, hNoHard, hFocusNe,
        hDesk, hVisorDesk, hSpaceNe]

/-- **Theorem 3 (`wezterm_bridge_cmd_tab_and_autohide`):**
    Because `terminal-o1-daemon` spawns an isolated `--always-new-process --class` PID and
    monitors `NSWorkspaceDidActivateApplicationNotification`, `⌘-Tab` to regular WezTerm
    windows focuses `.regularTerminalWindow win` without revealing the visor, and clicking any
    non-visor `other` target records `previousFocus = other`, auto-hides the visor, and keeps
    its warm PTY (`sessionBufferId`). -/
theorem wezterm_bridge_cmd_tab_and_autohide
    (s : MacState)
    (win : WindowId)
    (other : FocusTarget)
    (hOther : other ≠ .quickTerminalVisor) :
    let b := weztermCarbonBridgeBackend .ctrl_semicolon false false
    (stepCmdTabRegularWindow b s win).focus = .regularTerminalWindow win ∧
    (stepCmdTabRegularWindow b s win).visorVisible = false ∧
    (stepTerminalFocusLoss b s other).focus = other ∧
    (stepTerminalFocusLoss b s other).previousFocus = other ∧
    (stepTerminalFocusLoss b s other).visorVisible = false ∧
    (stepTerminalFocusLoss b s other).sessionBufferId = s.sessionBufferId := by
  have hOtherNe : (other == .quickTerminalVisor) = false := beq_false_of_ne hOther
  simp [stepCmdTabRegularWindow, stepTerminalFocusLoss, weztermCarbonBridgeBackend, hOtherNe]

/-- **Theorem 3b (`cmd_tab_respects_no_autohide`):**
    When `autoHideOnFocusLoss = false` (`--no-auto-hide`), `stepCmdTabRegularWindow` on an
    isolated backend preserves `s.visorVisible` rather than unconditionally hiding it. -/
theorem cmd_tab_respects_no_autohide
    (s : MacState)
    (win : WindowId) :
    let b := { weztermCarbonBridgeBackend .ctrl_semicolon false false with autoHideOnFocusLoss := false }
    (stepCmdTabRegularWindow b s win).visorVisible = s.visorVisible := by
  simp [stepCmdTabRegularWindow, weztermCarbonBridgeBackend]

/-- **Theorem 4 (`wezterm_bridge_roundtrip_toggle_restores_desktop_focus`):**
    Non-vacuous summon + toggle-off round-trip proof: starting from any well-formed non-visor
    Desktop focus (`s.focus ≠ .quickTerminalVisor`), pressing `Ctrl + ;` once summons
    `.quickTerminalVisor`, and pressing `Ctrl + ;` a second time hides the visor and restores
    the exact prior focus `s.focus`, `s.activeSpace`, and `s.sessionBufferId` in `k = 1` chord. -/
theorem wezterm_bridge_roundtrip_toggle_restores_desktop_focus
    (s : MacState)
    (spaceId : Nat)
    (allDesktops : Bool)
    (hWF : WellFormedFocusSpace s)
    (hSess : s.boundary = .normalUserSession)
    (hDesk : s.activeSpace = .desktop spaceId)
    (hVisorDesk : s.visorSpace = .desktop spaceId)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    let b := weztermCarbonBridgeBackend .ctrl_semicolon false allDesktops
    let (s1, m1) := stepTerminalHotkey b s
    let (s2, m2) := stepTerminalHotkey b s1
    s1.focus = .quickTerminalVisor ∧
    s1.visorVisible = true ∧
    m1.keystrokesIssued = 1 ∧
    s2.focus = s.focus ∧
    s2.visorVisible = false ∧
    s2.activeSpace = .desktop spaceId ∧
    s2.sessionBufferId = s.sessionBufferId ∧
    m2.keystrokesIssued = 1 ∧
    m2.spaceSwitchOccurred = false := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  have hNotFS : ∀ owner, s.focus ≠ .otherFullScreenApp owner := by
    intro owner hEq
    have hSpaceFS := hWF.1 owner hEq
    rw [hDesk] at hSpaceFS
    cases hSpaceFS
  cases hs : s.focus with
  | otherDesktopApp app =>
      cases allDesktops <;>
        simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
              visorHomeDesktop, triggerKeystrokeCount, hSess, hNoHard, hDesk, hVisorDesk, hs]
  | otherFullScreenApp owner =>
      exact False.elim (hNotFS owner hs)
  | regularTerminalWindow win =>
      cases allDesktops <;>
        simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
              visorHomeDesktop, triggerKeystrokeCount, hSess, hNoHard, hDesk, hVisorDesk, hs]
  | quickTerminalVisor =>
      exact False.elim (hNotVisor hs)

/-- **Theorem 4b (`wezterm_bridge_toggle_off_self_prev_safe`):**
    If the visor starts frontmost with no prior non-visor app (`s.previousFocus = .quickTerminalVisor`,
    matching `O1_ACTION_HIDE_ONLY`), toggling off hides the visor and never self-restores focus to
    `.quickTerminalVisor`. -/
theorem wezterm_bridge_toggle_off_self_prev_safe
    (s : MacState)
    (allDesktops : Bool)
    (hSess : s.boundary = .normalUserSession)
    (hVisor : s.focus = .quickTerminalVisor)
    (hSelfPrev : s.previousFocus = .quickTerminalVisor) :
    let (s', _) := stepTerminalHotkey (weztermCarbonBridgeBackend .ctrl_semicolon false allDesktops) s
    s'.visorVisible = false ∧
    s'.focus ≠ .quickTerminalVisor := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
        hSess, hNoHard, hVisor, hSelfPrev]

/-- **Theorem 5 (`wezterm_bridge_fullscreen_swooshes_space`):**
    Because stock `wezterm-gui` omits `setCollectionBehavior:` (`.fullScreenAuxiliary`),
    invoking `weztermCarbonBridgeBackend` while another app occupies a Native Full-Screen Space
    STILL focuses `.quickTerminalVisor` in `k = 1` chord, but transitions via a Mission Control
    Space switch (`spaceSwitchOccurred = true`). -/
theorem wezterm_bridge_fullscreen_swooshes_space
    (s : MacState)
    (owner : AppId)
    (allDesktops : Bool)
    (hSess : s.boundary = .normalUserSession)
    (hFS : s.activeSpace = .fullScreen owner)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    let (s', m) := stepTerminalHotkey (weztermCarbonBridgeBackend .ctrl_semicolon false allDesktops) s
    m.keystrokesIssued = 1 ∧
    s'.focus = .quickTerminalVisor ∧
    m.spaceSwitchOccurred = true := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  simp [stepTerminalHotkey, listenerReceivesEvent, weztermCarbonBridgeBackend,
        triggerKeystrokeCount, hSess, hNoHard, hFocusNe, hFS]

/-- **Theorem 6 (`iterm2_satisfies_universal_fullscreen_o1`):**
    Native `iTerm2` (`iterm2NativeBackend .ctrl_semicolon`) satisfies the full
    `SatisfiesUniversalFullScreenO1` contract across BOTH multi-Desktop and Native Full-Screen
    Spaces without requiring Accessibility permissions. -/
theorem iterm2_satisfies_universal_fullscreen_o1 (host : HostEnv) (acc : Bool) :
    SatisfiesUniversalFullScreenO1 host (iterm2NativeBackend .ctrl_semicolon acc) := by
  intro s hHost hSess hNotVisor
  have hNoHard : hardCollision s.host .ctrl_semicolon = false := by
    rw [hHost]
    exact (ctrl_semicolon_universal_zero_collision host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  unfold stepTerminalHotkey
  cases s.activeSpace <;>
    simp [listenerReceivesEvent, iterm2NativeBackend, triggerKeystrokeCount,
          hSess, hNoHard, hFocusNe]

/-- **Theorem 6b (`iterm2_roundtrip_toggle_restores_any_space_focus`):**
    Across BOTH Desktop Spaces AND Native Full-Screen Spaces, summoning and toggling off
    `iterm2NativeBackend` restores the exact prior focus and active Space with zero Space switches. -/
theorem iterm2_roundtrip_toggle_restores_any_space_focus
    (s : MacState)
    (acc : Bool)
    (hWF : WellFormedFocusSpace s)
    (hSess : s.boundary = .normalUserSession)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    let b := iterm2NativeBackend .ctrl_semicolon acc
    let (s1, m1) := stepTerminalHotkey b s
    let (s2, m2) := stepTerminalHotkey b s1
    s1.focus = .quickTerminalVisor ∧
    m1.spaceSwitchOccurred = false ∧
    s2.focus = s.focus ∧
    s2.activeSpace = s.activeSpace ∧
    s2.visorVisible = false ∧
    s2.sessionBufferId = s.sessionBufferId ∧
    m2.spaceSwitchOccurred = false := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  cases hsSpace : s.activeSpace with
  | desktop id =>
      have hNotFS : ∀ owner, s.focus ≠ .otherFullScreenApp owner := by
        intro owner hEq
        have hSpaceFS := hWF.1 owner hEq
        rw [hsSpace] at hSpaceFS
        cases hSpaceFS
      cases hsFocus : s.focus with
      | otherDesktopApp app =>
          simp [stepTerminalHotkey, listenerReceivesEvent, iterm2NativeBackend,
                triggerKeystrokeCount, hSess, hNoHard, hsSpace, hsFocus]
      | otherFullScreenApp owner =>
          exact False.elim (hNotFS owner hsFocus)
      | regularTerminalWindow win =>
          simp [stepTerminalHotkey, listenerReceivesEvent, iterm2NativeBackend,
                triggerKeystrokeCount, hSess, hNoHard, hsSpace, hsFocus]
      | quickTerminalVisor =>
          exact False.elim (hNotVisor hsFocus)
  | fullScreen owner =>
      have hFSFocus := hWF.2 owner hsSpace
      cases hFSFocus with
      | inl hOwner =>
          simp [stepTerminalHotkey, listenerReceivesEvent, iterm2NativeBackend,
                triggerKeystrokeCount, hSess, hNoHard, hsSpace, hOwner]
      | inr hVis =>
          exact False.elim (hNotVisor hVis)

/-- **Theorem 7 (`wezterm_patched_satisfies_universal_fullscreen_o1`):**
    Adding `.canJoinAllSpaces | .fullScreenAuxiliary` to `wezterm-gui` upgrades
    `WezTerm` + `terminal-o1-daemon` to full `SatisfiesUniversalFullScreenO1` parity. -/
theorem wezterm_patched_satisfies_universal_fullscreen_o1 (host : HostEnv) (acc : Bool) :
    SatisfiesUniversalFullScreenO1 host (weztermPatchedNSPanelBackend .ctrl_semicolon acc) := by
  intro s hHost hSess hNotVisor
  have hNoHard : hardCollision s.host .ctrl_semicolon = false := by
    rw [hHost]
    exact (ctrl_semicolon_universal_zero_collision host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  unfold stepTerminalHotkey
  cases s.activeSpace <;>
    simp [listenerReceivesEvent, weztermPatchedNSPanelBackend, weztermCarbonBridgeBackend,
          triggerKeystrokeCount, hSess, hNoHard, hFocusNe]

/-- **Theorem 8 (`ghostty_eventtap_blocked_by_secure_input`):**
    Backends relying on `CGEventTap` (`ghosttyNativeBackend`) fail to summon the visor
    whenever `s.secureEventInput = true` (e.g., focused in a password manager or prompt),
    even when macOS Accessibility permissions are granted (`acc = true`). -/
theorem ghostty_eventtap_blocked_by_secure_input
    (c : CandidateChord)
    (s : MacState)
    (hSec : s.secureEventInput = true)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    (stepTerminalHotkey (ghosttyNativeBackend c true) s).1.focus ≠ .quickTerminalVisor := by
  have hNo : listenerReceivesEvent (ghosttyNativeBackend c true) s = false := by
    cases s.boundary <;> simp [listenerReceivesEvent, ghosttyNativeBackend, hSec]
  simp [stepTerminalHotkey, hNo, hNotVisor]

/-- **Theorem 9 (`generic_app_bundle_summons_k1_but_not_isolated`):**
    `genericAppBundleBackend` (`terminal-o1-daemon --backend app`) achieves `k = 1`
    `SecureEventInput`-safe summon and warm session preservation without Accessibility,
    but shares a single bundle PID (`isolatedFromRegular = false`), so `⌘-Tab`bing to a
    regular window unhides the visor alongside regular windows (`visorVisible = true`). -/
theorem generic_app_bundle_summons_k1_but_not_isolated
    (s : MacState)
    (spaceId : Nat)
    (win : WindowId)
    (hSess : s.boundary = .normalUserSession)
    (hDesk : s.activeSpace = .desktop spaceId)
    (hNotVisor : s.focus ≠ .quickTerminalVisor) :
    let b := genericAppBundleBackend .ctrl_semicolon false false
    let (s', m) := stepTerminalHotkey b s
    m.keystrokesIssued = 1 ∧
    s'.focus = .quickTerminalVisor ∧
    s'.sessionBufferId = s.sessionBufferId ∧
    (stepCmdTabRegularWindow b s win).visorVisible = true ∧
    (stepCmdTabRegularWindow b s win).focus = .quickTerminalVisor := by
  have hNoHard : hardCollision s.host .ctrl_semicolon = false :=
    (ctrl_semicolon_universal_zero_collision s.host).1
  have hFocusNe : (s.focus == .quickTerminalVisor) = false := beq_false_of_ne hNotVisor
  simp [stepTerminalHotkey, stepCmdTabRegularWindow, listenerReceivesEvent,
        genericAppBundleBackend, triggerKeystrokeCount, hSess, hNoHard, hFocusNe, hDesk]

end TerminalO1
