-- SPDX-License-Identifier: MIT
/-
  TerminalO1/Spec.lean
  Terminal-Agnostic Formal Specification of O(1) Global Quick Terminal Invocation on macOS.

  Abstracts the OS dispatch, Mission Control Desktop & Full-Screen Space compositing,
  focus restoration (including toggle-off), warm PTY preservation, and process-isolation
  semantics away from any single terminal emulator so any backend (`iTerm2`, `WezTerm`,
  `Ghostty`, `Alacritty`, `kitty`, `Terminal.app`) can be evaluated against three tiers:
  1. `SatisfiesSameDesktopAndSecureO1`:
     `k = 1`, `0ms` animation, zero Space switch, target-screen placement, warm session
     retention, and `SecureEventInput` resilience (with zero Accessibility permission)
     whenever invoked on the visor's Desktop Space (including all single-Desktop setups).
  2. `SatisfiesDesktopAndSecureO1`:
     Strengthens Tier 1 to guarantee zero Space switch across ALL Mission Control Desktop
     Spaces (`joinsAllDesktopSpaces = true`, e.g. `canJoinAllSpaces` or Dock *All Desktops*).
  3. `SatisfiesUniversalFullScreenO1`:
     Strengthens Tier 2 to ALSO guarantee in-place overlay over macOS Native Full-Screen
     Spaces (`spaceSwitchOccurred = false` when `activeSpace = .fullScreen owner`).
-/
import TerminalO1.CollisionSpace

namespace TerminalO1

abbrev AppId    := Nat
abbrev WindowId := Nat
abbrev ScreenId := Nat

/-- Abstract focus state across arbitrary macOS applications and terminal windows. -/
inductive FocusTarget where
  | otherDesktopApp       (app : AppId)
  | otherFullScreenApp    (app : AppId)
  | regularTerminalWindow (win : WindowId) -- Normal window of the same terminal emulator
  | quickTerminalVisor                     -- Dedicated O(1) Quick Terminal visor
  deriving DecidableEq, Repr

/-- Active macOS Mission Control Space on the target display. -/
inductive SpaceKind where
  | desktop    (spaceId : Nat)
  | fullScreen (ownerApp : AppId)
  deriving DecidableEq, Repr

/-- OS session security & hardware input boundary. -/
inductive BoundaryState where
  | normalUserSession
  | lockScreen
  | exclusiveVMGrab
  deriving DecidableEq, Repr

/-- How a terminal backend (or its companion daemon) listens for global hotkeys on macOS. -/
inductive GlobalListenerKind where
  | none                                  -- No global listener when unfocused (e.g. stock WezTerm)
  | carbonHotKey (chord : CandidateChord) -- Tier-2 Carbon `RegisterEventHotKey`
  | eventTap     (chord : CandidateChord) -- Tier-3 Quartz `CGEventTap` / `NSEvent` global monitor
  | modifierDoubleTap                     -- Tier-3 Quartz `CGEventTap` sequential modifier tap
  deriving DecidableEq, Repr

/-- How the backend's visor window composites over macOS Native Full-Screen Spaces. -/
inductive FullScreenCompositing where
  | currentDesktopOnly       -- Cannot summon while a Full-Screen Space is active
  | desktopSpacesSwoosh      -- Standard `NSWindow` (`AlwaysOnTop` floats on Desktop, swooshes from Full-Screen)
  | fullScreenAuxiliaryPanel -- `NSPanel` with `.canJoinAllSpaces | .fullScreenAuxiliary`
  deriving DecidableEq, Repr

/-- Terminal-agnostic capability & configuration descriptor for any backend.
    Note on `tracksCursorScreen`: `iTerm2` (`Screen = -2`) queries mouse-cursor display on every
    reveal; `WezTerm` (`wezterm.gui.screens().active` in `wezterm-quick.lua`) snaps to the active
    display on cold `gui-startup` and re-snaps on `window-focus-changed`. -/
structure TerminalBackendSpec where
  name                   : String
  listener               : GlobalListenerKind
  compositing            : FullScreenCompositing
  joinsAllDesktopSpaces  : Bool  -- Joins all Mission Control Desktop Spaces (`canJoinAllSpaces` or Dock *All Desktops*)
  tracksCursorScreen     : Bool  -- Targets active/cursor display (`Screen = -2` or `screens().active`)
  zeroAnimReveal         : Bool  -- `0ms` instant frame reveal (no slide animation)
  autoHideOnFocusLoss    : Bool  -- Hides visor automatically when focus moves to another app
  isolatedFromRegular    : Bool  -- Separate profile/PID so `⌘-Tab` & `⌘W` on regular windows don't interfere
  preservesSessionOnHide : Bool  -- Retains warm PTY/session buffer across hide/toggle-off
  listenerResident       : Bool  -- Listener process kept alive at login (`Login Items` or `LaunchAgent`)
  accessibilityGranted   : Bool  -- Whether macOS Accessibility/Input Monitoring is granted to the listener
  deriving DecidableEq, Repr

/-- Instantaneous macOS runtime state prior to user hotkey or focus transition. -/
structure MacState where
  host             : HostEnv
  focus            : FocusTarget
  previousFocus    : FocusTarget
  activeSpace      : SpaceKind
  visorSpace       : SpaceKind
  cursorScreen     : ScreenId
  visorScreen      : ScreenId
  visorVisible     : Bool
  secureEventInput : Bool
  boundary         : BoundaryState
  sessionBufferId  : Nat
  deriving DecidableEq, Repr

/-- Observable invocation metrics for a single hotkey action. -/
structure InvocationMetrics where
  keystrokesIssued    : Nat
  animationDelayMs    : Nat
  spaceSwitchOccurred : Bool
  deriving DecidableEq, Repr

/-- Well-formedness invariant relating macOS focus state and Mission Control Full-Screen Spaces:
    a full-screen app only holds focus on its own `.fullScreen app` Space, and a `.fullScreen app`
    Space only hosts either its owner app or an overlaid `.quickTerminalVisor`. -/
def WellFormedFocusSpace (s : MacState) : Prop :=
  (∀ app, s.focus = .otherFullScreenApp app → s.activeSpace = .fullScreen app) ∧
  (∀ app, s.activeSpace = .fullScreen app →
    s.focus = .otherFullScreenApp app ∨ s.focus = .quickTerminalVisor)

/-- Whether macOS `WindowServer` delivers the global shortcut to the backend's listener. -/
def listenerReceivesEvent (b : TerminalBackendSpec) (s : MacState) : Bool :=
  (s.boundary == .normalUserSession) &&
  b.listenerResident &&
  match b.listener with
  | .none              => false
  | .carbonHotKey c    => !(hardCollision s.host c)
  | .eventTap c        => b.accessibilityGranted && !s.secureEventInput && !(hardCollision s.host c)
  | .modifierDoubleTap => b.accessibilityGranted && !s.secureEventInput

/-- Number of physical keystrokes/chords required by the configured trigger. -/
def triggerKeystrokeCount (b : TerminalBackendSpec) : Nat :=
  match b.listener with
  | .none              => 0
  | .carbonHotKey _    => 1
  | .eventTap _        => 1
  | .modifierDoubleTap => 2

/-- Desktop Space hosting a standard `NSWindow` visor when it does not join all Spaces. -/
def visorHomeDesktop (s : MacState) : SpaceKind :=
  match s.visorSpace with
  | .desktop vid  => .desktop vid
  | .fullScreen _ => .desktop 0

/-- Terminal-agnostic transition relation for a single hotkey invocation (both summon and toggle-off).
    Matches `o1_decide_hotkey_action` in `src/terminal_o1_daemon.m`:
    - When `s.focus == .quickTerminalVisor`, toggles off: hides the visor, restores `s.previousFocus`
      (or falls back to `.otherDesktopApp 0` when `s.previousFocus == .quickTerminalVisor`, matching
      `O1_ACTION_HIDE_ONLY`), and restores the target app's Space.
    - When `s.focus != .quickTerminalVisor`, summons the visor: saves `previousFocus := s.focus` and
      evaluates both multi-Desktop (`joinsAllDesktopSpaces`) and Full-Screen (`compositing`) behavior. -/
def stepTerminalHotkey (b : TerminalBackendSpec) (s : MacState) : MacState × InvocationMetrics :=
  let ks := triggerKeystrokeCount b
  let animMs := if b.zeroAnimReveal then 0 else 200
  if !(listenerReceivesEvent b s) then
    (s, { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := false })
  else
    let targetScr := if b.tracksCursorScreen then s.cursorScreen else 0
    let nextSess := if b.preservesSessionOnHide then s.sessionBufferId else s.sessionBufferId + 1
    if s.focus == .quickTerminalVisor then
      let restoredFocus :=
        if s.previousFocus == .quickTerminalVisor then .otherDesktopApp 0 else s.previousFocus
      let restoredSpace := match restoredFocus, s.activeSpace with
        | .otherFullScreenApp owner, _ => SpaceKind.fullScreen owner
        | _, .desktop id               => SpaceKind.desktop id
        | _, .fullScreen _             => visorHomeDesktop s
      let switched := (restoredSpace != s.activeSpace)
      ({ s with
          focus := restoredFocus
          activeSpace := restoredSpace
          visorVisible := false
          sessionBufferId := nextSess },
       { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := switched })
    else
      match s.activeSpace, b.compositing with
      | .desktop activeId, _ =>
          let destSpace :=
            if b.joinsAllDesktopSpaces then SpaceKind.desktop activeId
            else visorHomeDesktop s
          let switched := (destSpace != SpaceKind.desktop activeId)
          ({ s with
              focus := .quickTerminalVisor
              previousFocus := s.focus
              activeSpace := destSpace
              visorSpace := destSpace
              visorScreen := targetScr
              visorVisible := true
              sessionBufferId := nextSess },
           { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := switched })
      | .fullScreen owner, .fullScreenAuxiliaryPanel =>
          ({ s with
              focus := .quickTerminalVisor
              previousFocus := s.focus
              activeSpace := .fullScreen owner
              visorSpace := .fullScreen owner
              visorScreen := targetScr
              visorVisible := true
              sessionBufferId := nextSess },
           { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := false })
      | .fullScreen _, .desktopSpacesSwoosh =>
          -- Standard `NSWindow` without `.fullScreenAuxiliary` summons the visor on its Desktop Space,
          -- incurring a macOS Mission Control Space switch (`spaceSwitchOccurred = true`).
          let destSpace := visorHomeDesktop s
          ({ s with
              focus := .quickTerminalVisor
              previousFocus := s.focus
              activeSpace := destSpace
              visorSpace := destSpace
              visorScreen := targetScr
              visorVisible := true
              sessionBufferId := nextSess },
           { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := true })
      | .fullScreen _, .currentDesktopOnly =>
          (s, { keystrokesIssued := ks, animationDelayMs := animMs, spaceSwitchOccurred := false })

/-- Focus-change transition when workspace focus activates `target`
    (mirrors `o1_decide_focus_change` and `onAppActivated:` in `src/terminal_o1_daemon.m`). -/
def stepTerminalFocusLoss (b : TerminalBackendSpec) (s : MacState) (target : FocusTarget) : MacState :=
  if target == .quickTerminalVisor then
    { s with focus := .quickTerminalVisor, visorVisible := true }
  else
    let hideNow := b.autoHideOnFocusLoss && s.visorVisible
    { s with
        focus := target
        previousFocus := target
        visorVisible := if b.autoHideOnFocusLoss then false else s.visorVisible
        sessionBufferId :=
          if hideNow && !b.preservesSessionOnHide then s.sessionBufferId + 1 else s.sessionBufferId }

/-- `⌘-Tab` transition to a regular terminal window `win` of the same terminal emulator.
    Respects both `b.isolatedFromRegular` and `b.autoHideOnFocusLoss`. -/
def stepCmdTabRegularWindow (b : TerminalBackendSpec) (s : MacState) (win : WindowId) : MacState :=
  if b.isolatedFromRegular then
    let hideNow := b.autoHideOnFocusLoss && s.visorVisible
    { s with
        focus := .regularTerminalWindow win
        previousFocus := .regularTerminalWindow win
        visorVisible := if b.autoHideOnFocusLoss then false else s.visorVisible
        sessionBufferId :=
          if hideNow && !b.preservesSessionOnHide then s.sessionBufferId + 1 else s.sessionBufferId }
  else
    -- Non-isolated bundle (`--backend app`): activating the bundle unhides all of its windows together.
    { s with focus := .quickTerminalVisor, visorVisible := true }

/-! ### Formal Terminal-Agnostic O(1) Contracts -/

/-- **Tier-1 Contract (`SatisfiesSameDesktopAndSecureO1`):**
    Guarantees `k = 1`, `0ms` animation, zero Space switch, cursor/active-display placement,
    warm PTY preservation, and `SecureEventInput` resilience on any unlocked Desktop Space
    matching `s.visorSpace` (covering all single-Desktop workflows without Dock tweaks). -/
def SatisfiesSameDesktopAndSecureO1 (host : HostEnv) (b : TerminalBackendSpec) : Prop :=
  ∀ (s : MacState) (spaceId : Nat),
    s.host = host →
    s.boundary = .normalUserSession →
    s.activeSpace = .desktop spaceId →
    s.visorSpace = .desktop spaceId →
    s.focus ≠ .quickTerminalVisor →
    let (s', m) := stepTerminalHotkey b s
    m.keystrokesIssued = 1 ∧
    m.animationDelayMs = 0 ∧
    m.spaceSwitchOccurred = false ∧
    s'.focus = .quickTerminalVisor ∧
    s'.visorVisible = true ∧
    s'.visorScreen = s.cursorScreen ∧
    s'.activeSpace = .desktop spaceId ∧
    s'.sessionBufferId = s.sessionBufferId

/-- **Tier-2 Contract (`SatisfiesDesktopAndSecureO1`):**
    Guarantees `k = 1`, `0ms` animation, zero Space switch, cursor/active-display placement,
    warm PTY preservation, and `SecureEventInput` resilience across ALL unlocked Mission Control
    Desktop Spaces (`activeSpace = .desktop spaceId`), regardless of `s.visorSpace`. -/
def SatisfiesDesktopAndSecureO1 (host : HostEnv) (b : TerminalBackendSpec) : Prop :=
  ∀ (s : MacState) (spaceId : Nat),
    s.host = host →
    s.boundary = .normalUserSession →
    s.activeSpace = .desktop spaceId →
    s.focus ≠ .quickTerminalVisor →
    let (s', m) := stepTerminalHotkey b s
    m.keystrokesIssued = 1 ∧
    m.animationDelayMs = 0 ∧
    m.spaceSwitchOccurred = false ∧
    s'.focus = .quickTerminalVisor ∧
    s'.visorVisible = true ∧
    s'.visorScreen = s.cursorScreen ∧
    s'.activeSpace = .desktop spaceId ∧
    s'.sessionBufferId = s.sessionBufferId

/-- **Tier-3 Contract (`SatisfiesUniversalFullScreenO1`):**
    Strictly stronger contract guaranteeing the exact same `k = 1`, `0ms`, zero-Space-switch
    in-place overlay across BOTH multi-Desktop Spaces AND macOS Native Full-Screen Spaces. -/
def SatisfiesUniversalFullScreenO1 (host : HostEnv) (b : TerminalBackendSpec) : Prop :=
  ∀ (s : MacState),
    s.host = host →
    s.boundary = .normalUserSession →
    s.focus ≠ .quickTerminalVisor →
    let (s', m) := stepTerminalHotkey b s
    m.keystrokesIssued = 1 ∧
    m.animationDelayMs = 0 ∧
    m.spaceSwitchOccurred = false ∧
    s'.focus = .quickTerminalVisor ∧
    s'.visorVisible = true ∧
    s'.visorScreen = s.cursorScreen ∧
    s'.activeSpace = s.activeSpace ∧
    s'.sessionBufferId = s.sessionBufferId

/-- Non-vacuity witness for `preservesSessionOnHide`: any backend with `preservesSessionOnHide = false`
    allocates a fresh session ID (`sessionBufferId + 1 ≠ sessionBufferId`) when toggled off. -/
theorem session_not_preserved_when_ephemeral
    (b : TerminalBackendSpec)
    (s : MacState)
    (hRecv : listenerReceivesEvent b s = true)
    (hVisor : s.focus = .quickTerminalVisor)
    (hEphemeral : b.preservesSessionOnHide = false) :
    (stepTerminalHotkey b s).1.sessionBufferId ≠ s.sessionBufferId := by
  have hStep : (stepTerminalHotkey b s).1.sessionBufferId = s.sessionBufferId + 1 := by
    simp [stepTerminalHotkey, hRecv, hVisor, hEphemeral]
  rw [hStep]
  exact Nat.succ_ne_self s.sessionBufferId

/-- Universal Lock-Screen Security Theorem: NO terminal backend in this architecture ever
    exposes an interactive shell when macOS is at the Lock Screen. -/
theorem lock_screen_safe_for_all_backends
    (b : TerminalBackendSpec)
    (s : MacState)
    (hLock : s.boundary = .lockScreen) :
    (stepTerminalHotkey b s).1 = s := by
  have hNo : listenerReceivesEvent b s = false := by
    simp [listenerReceivesEvent, hLock]
  simp [stepTerminalHotkey, hNo]

end TerminalO1
