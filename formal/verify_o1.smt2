; SPDX-License-Identifier: MIT
; =============================================================================
; formal/verify_o1.smt2
; Terminal-Agnostic SMT-LIB2 Verification of O(1) Global Quick Terminal
; Covers: iTerm2 (Native), WezTerm (Stock vs Carbon Bridge), and Ghostty
; Includes: Summon, Toggle-Off Focus Restoration, & Multi-Desktop Space Tracking
; Run with: z3 formal/verify_o1.smt2
; =============================================================================
(set-logic ALL)
(set-option :produce-models true)

(declare-datatypes () (
  (FocusState OtherDesktopApp OtherFullScreenApp RegularTerminalWindow QuickTerminalVisor)
  (SpaceKind DesktopSpace FullScreenSpace)
  (BoundaryState NormalUserSession LockScreen ExclusiveVMGrab)
  (ListenerKind NoListener CarbonHotKey EventTap ModifierDoubleTap)
  (CompositingKind CurrentDesktopOnly DesktopSpacesSwoosh FullScreenAuxPanel)
))

; --- Environment State ---
(declare-const focus FocusState)
(declare-const previous_focus FocusState)
(declare-const visor_visible Bool)
(declare-const active_space SpaceKind)
(declare-const active_desktop_id Int)
(declare-const visor_desktop_id Int)
(declare-const cursor_screen Int)
(declare-const secure_event_input Bool)
(declare-const boundary BoundaryState)
(declare-const symbolic_conflict Bool)
(declare-const carbon_peer_conflict Bool)

; --- Terminal-Agnostic Backend Parameters ---
(declare-const listener ListenerKind)
(declare-const compositing CompositingKind)
(declare-const joins_all_desktops Bool)
(declare-const tracks_cursor_screen Bool)
(declare-const zero_anim_reveal Bool)
(declare-const listener_resident Bool)
(declare-const accessibility_granted Bool)

(define-fun well_formed_env () Bool
  (and (>= cursor_screen 0)
       (>= active_desktop_id 0)
       (>= visor_desktop_id 0)
       (=> (= focus OtherFullScreenApp) (= active_space FullScreenSpace))
       (=> (= active_space FullScreenSpace)
           (or (= focus OtherFullScreenApp) (= focus QuickTerminalVisor)))
       (=> (= focus QuickTerminalVisor) visor_visible)
       (=> (and (= focus QuickTerminalVisor) (= active_space FullScreenSpace))
           (= previous_focus OtherFullScreenApp))
       (=> (and (= focus QuickTerminalVisor)
                (= compositing FullScreenAuxPanel)
                (= previous_focus OtherFullScreenApp))
           (= active_space FullScreenSpace))))

(define-fun in_scope_session () Bool
  (and well_formed_env
       (= boundary NormalUserSession)))

(define-fun in_scope_any_space () Bool
  (and in_scope_session
       (not (= focus QuickTerminalVisor))))

(define-fun in_scope_desktop_space () Bool
  (and in_scope_any_space
       (= active_space DesktopSpace)))

(define-fun event_delivered () Bool
  (and (= boundary NormalUserSession)
       listener_resident
       (ite (= listener NoListener) false
       (ite (= listener CarbonHotKey)
            (and (not symbolic_conflict) (not carbon_peer_conflict))
       (ite (= listener EventTap)
            (and accessibility_granted (not secure_event_input)
                 (not symbolic_conflict) (not carbon_peer_conflict))
            (and accessibility_granted (not secure_event_input)))))))

(define-fun keystrokes () Int
  (ite (= listener NoListener) 0
  (ite (= listener ModifierDoubleTap) 2 1)))

(define-fun can_act () Bool
  (and event_delivered
       (ite (and (not (= focus QuickTerminalVisor)) (= active_space FullScreenSpace))
            (not (= compositing CurrentDesktopOnly))
            true)))

(define-fun restored_focus () FocusState
  (ite (= previous_focus QuickTerminalVisor) OtherDesktopApp previous_focus))

(define-fun next_focus () FocusState
  (ite can_act
       (ite (= focus QuickTerminalVisor) restored_focus QuickTerminalVisor)
       focus))

(define-fun next_previous_focus () FocusState
  (ite (and can_act (not (= focus QuickTerminalVisor)))
       focus
       previous_focus))

(define-fun next_visor_visible () Bool
  (ite can_act
       (not (= focus QuickTerminalVisor))
       visor_visible))

(define-fun space_switch_occurred () Bool
  (and can_act
       (ite (= focus QuickTerminalVisor)
            (ite (= restored_focus OtherFullScreenApp)
                 (not (= active_space FullScreenSpace))
                 (= active_space FullScreenSpace))
            (or (and (= active_space FullScreenSpace)
                     (= compositing DesktopSpacesSwoosh))
                (and (= active_space DesktopSpace)
                     (not joins_all_desktops)
                     (not (= active_desktop_id visor_desktop_id)))))))

(define-fun target_screen () Int
  (ite tracks_cursor_screen cursor_screen 0))

(define-fun anim_ms () Int
  (ite zero_anim_reveal 0 200))

; --- Concrete Terminal Backend Profiles ---
(define-fun is_iterm2_native () Bool
  (and (= listener CarbonHotKey)
       (not symbolic_conflict)
       (not carbon_peer_conflict)
       (= compositing FullScreenAuxPanel)
       joins_all_desktops
       tracks_cursor_screen
       zero_anim_reveal
       listener_resident))

(define-fun is_wezterm_stock () Bool
  (= listener NoListener))

(define-fun is_wezterm_carbon_bridge () Bool
  (and (= listener CarbonHotKey)
       (not symbolic_conflict)
       (not carbon_peer_conflict)
       (= compositing DesktopSpacesSwoosh)
       tracks_cursor_screen
       zero_anim_reveal
       listener_resident))

(define-fun is_ghostty_eventtap () Bool
  (and (= listener EventTap)
       (not symbolic_conflict)
       (not carbon_peer_conflict)
       (= compositing FullScreenAuxPanel)
       joins_all_desktops
       tracks_cursor_screen
       zero_anim_reveal
       listener_resident))

; =============================================================================
; PROOF 1: iTerm2 Native Universal Summon & Toggle-Off O(1) (unsat)
; =============================================================================
(push)
(echo "--- Proof 1: iTerm2 Native Universal Summon + Toggle-Off O(1) across Desktop, FullScreen & SecureInput (expect unsat) ---")
(assert in_scope_session)
(assert is_iterm2_native)
(assert (not (and (= keystrokes 1)
                  (= anim_ms 0)
                  (not space_switch_occurred)
                  (=> (not (= focus QuickTerminalVisor))
                      (and (= next_focus QuickTerminalVisor)
                           (= next_previous_focus focus)
                           next_visor_visible
                           (= target_screen cursor_screen)))
                  (=> (= focus QuickTerminalVisor)
                      (and (not next_visor_visible)
                           (not (= next_focus QuickTerminalVisor))
                           (=> (not (= previous_focus QuickTerminalVisor))
                               (= next_focus previous_focus)))))))
(check-sat)
(pop)

; =============================================================================
; PROOF 2: Stock WezTerm Cannot Invoke Globally From ANY Unfocused State (unsat)
; =============================================================================
(push)
(echo "--- Proof 2: Stock WezTerm Impossibility When Unfocused (expect unsat) ---")
(assert in_scope_any_space)
(assert is_wezterm_stock)
(assert (= next_focus QuickTerminalVisor))
(check-sat)
(pop)

; =============================================================================
; PROOF 3: WezTerm + Carbon Bridge Summon & Toggle-Off O(1) on Desktop Space (unsat)
; =============================================================================
(push)
(echo "--- Proof 3: WezTerm + Carbon Bridge Desktop + SecureInput Summon & Toggle-Off O(1) (expect unsat) ---")
(assert in_scope_session)
(assert (= active_space DesktopSpace))
(assert (or joins_all_desktops (= active_desktop_id visor_desktop_id)))
(assert (=> (= focus QuickTerminalVisor) (not (= previous_focus OtherFullScreenApp))))
(assert is_wezterm_carbon_bridge)
(assert (not (and (= keystrokes 1)
                  (= anim_ms 0)
                  (not space_switch_occurred)
                  (=> (not (= focus QuickTerminalVisor))
                      (and (= next_focus QuickTerminalVisor)
                           (= next_previous_focus focus)
                           next_visor_visible
                           (= target_screen cursor_screen)))
                  (=> (= focus QuickTerminalVisor)
                      (and (not next_visor_visible)
                           (not (= next_focus QuickTerminalVisor))
                           (=> (not (= previous_focus QuickTerminalVisor))
                               (= next_focus previous_focus)))))))
(check-sat)
(pop)

; =============================================================================
; WITNESS 4: WezTerm + Carbon Bridge Space-Switch Boundary (FullScreen or Cross-Desktop) (sat)
; =============================================================================
(push)
(echo "--- Witness 4: WezTerm + Carbon Bridge Space-Switch Boundary when joins_all_desktops=false or FullScreen (expect sat) ---")
(assert in_scope_any_space)
(assert is_wezterm_carbon_bridge)
(assert (not joins_all_desktops))
(assert space_switch_occurred)
(check-sat)
(get-value (focus active_space active_desktop_id visor_desktop_id next_focus space_switch_occurred))
(pop)

; =============================================================================
; WITNESS 5: EventTap Backend (e.g. Ghostty global:) Blocked by SecureEventInput (sat)
; =============================================================================
(push)
(echo "--- Witness 5: EventTap Blocked Under SecureEventInput=true (expect sat) ---")
(assert in_scope_desktop_space)
(assert is_ghostty_eventtap)
(assert accessibility_granted)
(assert (not (= next_focus QuickTerminalVisor)))
(check-sat)
(get-value (focus secure_event_input next_focus))
(pop)
