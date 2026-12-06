# Engineering Design, Assessment & Implementation: Terminal-Agnostic $O(1)$ Quick Terminal on macOS

- **Status:** Implemented & Formally Verified (Lean 4 `v4.36.0` + Z3 SMT-LIB2 & Symbolic Python Z3 + Native `clang` Carbon Daemon)
- **Evaluated Terminal Backends:** `WezTerm`, `iTerm2`, `Ghostty` ([Discussion #3610](https://github.com/ghostty-org/ghostty/discussions/3610#discussioncomment-11680655)), and generic macOS `.app` terminals (`Alacritty`, `kitty`, `Terminal.app`)

---

## 1. Executive Summary

### Goal

When keyboard focus is on **any** non-visor application in macOS, issuing **a single keyboard chord ($k = 1 \in O(1)$)** must immediately summon a persistent, top-of-screen terminal visor with `0ms` slide animation—without breaking regular windows of the same terminal emulator, without requiring macOS Accessibility permissions, and without failing when password managers or prompts enable macOS `SecureEventInput`. Pressing the same chord while the visor is focused must immediately hide the visor and restore the previously focused application while keeping the warm PTY session alive.

### Summary of Multi-Terminal Findings & Deliverables

| Terminal Backend | Out-of-the-Box Global $O(1)$? | Architecture in This Repo | Desktop + `SecureEventInput` $O(1)$ | Multi-Desktop & Full-Screen Space Behavior | Regular Window Isolation | Accessibility Required? |
| :--- | :---: | :--- | :---: | :--- | :---: | :---: |
| **`iTerm2`** | **Yes** *(when configured)* | Native Dedicated Hotkey Profile ([iterm2-quick-terminal.json](backends/iterm2/iterm2-quick-terminal.json)) | **Proved (`QED`)** | **In-place overlay** across all Desktops & Native Full-Screen (`NSPanel` `.fullScreenAuxiliary`) | **Yes** (Dedicated Profile) | **No** |
| **`WezTerm` (Stock)** | **No** ($k = \infty$) | *N/A — `wezterm-gui` imports zero global hotkey APIs* | **Disproved (`QED`)** | *Cannot summon when unfocused* | *N/A* | *N/A* |
| **`WezTerm` + `terminal-o1-daemon`** | **Implemented Here** | Native Carbon bridge ([terminal_o1_daemon.m](src/terminal_o1_daemon.m)) + isolated `--class` visor ([wezterm-quick.lua](backends/wezterm/wezterm-quick.lua)) | **Proved (`QED`)** (`< 5ms` warm reveal) | Zero Space switch on same Desktop or with Dock *All Desktops*; Space switch from Native Full-Screen *(see §2.2)* | **Yes** (`--always-new-process --class`) | **No** |
| **`Ghostty` (`global:`)** | **Yes** *(when configured)* | Native `toggle_quick_terminal` (`CGEventTap`) | **Blocked** when `SecureEventInput = true` (`sat` witness) | **In-place overlay** (`NSPanel` `.fullScreenAuxiliary`) | **Yes** (Quick Terminal) | **Yes** |
| **Generic (`Alacritty`, `kitty`, `Terminal.app`)** | **No** | `terminal-o1-daemon --backend app --bundle-id <id>` | **Supported (`k = 1`)** | Standard `NSWindow` Space behavior | **No** *(whole-app `[hide]`/`[unhide]`)* | **No** |

---

## 2. Engineering Assessment of Stock `WezTerm`

### 2.1 Binary & Upstream Evidence: Does Stock WezTerm Have $O(1)$ Global Quick Terminal?

**Assessment Result: No.** Stock WezTerm cannot summon or toggle a terminal window via a single shortcut when WezTerm does not already hold keyboard focus:

1. **Mach-O Symbol Table Audit (`wezterm-gui`):**
   Inspecting undefined dynamic imports (`nm -u`) across `arm64` and `x86_64` slices of `wezterm-gui` confirms **zero imports** of `RegisterEventHotKey`, `InstallEventHandler`, `CGEventTapCreate`, or global `NSEvent` monitors. Although `wezterm-gui` links `Carbon.framework` (for keyboard layout translation), all `config.keys` bindings in `wezterm.lua` are dispatched strictly at **Tier 4** (local AppKit responder chain when `WezTerm` is already focused). This matches upstream feature request [`wez/wezterm#1751`](https://github.com/wez/wezterm/issues/1751).
2. **Mach-O Selector Audit for Mission Control Desktop & Full-Screen Spaces (`NSWindowCollectionBehavior`):**
   Binary selector inspection of `wezterm-gui` confirms:
   - **Present:** `setLevel:` (`AlwaysOnTop` $\rightarrow$ `NSFloatingWindowLevel = 3`), `gui-startup`, `window-focus-changed`.
   - **Absent:** `NSPanel`, `setCollectionBehavior:`, `canJoinAllSpaces`, `moveToActiveSpace`, `fullScreenAuxiliary`.
   This has two concrete runtime consequences modeled directly in [TerminalO1/Spec.lean](formal/TerminalO1/Spec.lean) (`joinsAllDesktopSpaces` and `compositing`):
   - **Multiple Mission Control Desktop Spaces:** Because stock `wezterm-gui` windows default to `NSWindowCollectionBehaviorDefault` (`joinsAllDesktopSpaces = false`), single-Desktop setups (`activeSpace = visorSpace`) incur zero Space switches, whereas unhiding a warm visor window created on `Desktop 1` while working on `Desktop 2` causes macOS to switch back to `Desktop 1` (`wezterm_bridge_cross_desktop_switches_space`). **Zero-patch workaround:** while the visor is open, right-click its Dock icon and select **Options -> Assign To -> All Desktops** (`joinsAllDesktopSpaces = true`, proved in `wezterm_bridge_all_desktops_satisfies_desktop_and_secure_o1`).
   - **macOS Native Full-Screen Spaces:** Standard `NSWindow` instances without `NSWindowCollectionBehaviorFullScreenAuxiliary` cannot composite directly over another app's green-button Full-Screen Space; invoking the visor from a Full-Screen Space focuses the visor in `k = 1` chord via a Mission Control Space switch (`wezterm_bridge_fullscreen_swooshes_space`).
3. **Multi-Monitor Behavior (`wezterm.gui.screens().active` vs. `iTerm2` `Screen = -2`):**
   - **Process & Mux Class Isolation:** `wezterm-gui --config-file ... start --always-new-process --class org.wezfurlong.wezterm.quick` runs a dedicated visor process completely isolated from regular `WezTerm` windows (`org.wezfurlong.wezterm`).
   - **Cold vs. Warm Display Placement:** In [wezterm-quick.lua](backends/wezterm/wezterm-quick.lua), `gui-startup` and `window-focus-changed` query `wezterm.gui.screens().active` and call `window:set_position(x, y)` + `window:set_inner_size(w, h)` (`100%` width $\times$ `45%` height, `window_decorations = 'RESIZE'`, `AlwaysOnTop`). On cold launch (`gui-startup`), `screens().active` places the visor on the currently active display. On warm unhide (`[visor unhide]` + `[visor activate]`), `window-focus-changed` fires after the visor window itself gains focus, snapping/resizing the visor on the display where that visor window resides (requiring zero Accessibility or `CGWindow` screen-inspection permissions). By contrast, `iTerm2`'s native `Screen = -2` queries mouse-cursor coordinates before revealing its `NSPanel` on every toggle.

### 2.2 Closing the Upstream Full-Screen & All-Desktops Gap (Optional ~10-Line Upstream WezTerm Patch)

Theorem `wezterm_patched_satisfies_universal_fullscreen_o1` in [TerminalO1/Backends.lean](formal/TerminalO1/Backends.lean) proves that adding `NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary` in upstream `wezterm` (`window/src/os/macos/window.rs` inside `WindowInner::set_window_level`):
```rust
// NSWindowCollectionBehaviorCanJoinAllSpaces (1 << 0) | NSWindowCollectionBehaviorFullScreenAuxiliary (1 << 8)
let _: () = msg_send![ns_window, setCollectionBehavior: (1usize << 0) | (1usize << 8)];
```
when `AlwaysOnTop` is active promotes `WezTerm` + `terminal-o1-daemon` to full `SatisfiesUniversalFullScreenO1` parity across both multi-Desktop and Native Full-Screen Spaces.

---

## 3. Terminal-Agnostic Architecture & Native WezTerm Implementation

To give `WezTerm` (and any other macOS terminal lacking built-in global hotkeys) $O(1)$ invocation with **zero third-party runtime dependencies** (no Hammerspoon, no Karabiner, no Accessibility permissions), [src/terminal_o1_daemon.m](src/terminal_o1_daemon.m) compiles to `terminal-o1-daemon` and pairs with [backends/wezterm/wezterm-quick.lua](backends/wezterm/wezterm-quick.lua).

```mermaid
sequenceDiagram
    participant User
    participant WS as macOS WindowServer (HIToolbox)
    participant Daemon as terminal-o1-daemon (Accessory Agent)
    participant Visor as Isolated wezterm-gui (--class ...quick)
    participant Regular as Regular WezTerm / Other Apps

    Note over Daemon,WS: Startup: RegisterEventHotKey(vk=41, controlKey=4096) [0 Accessibility, SecureInput-Safe]
    User->>WS: Press Ctrl + ; (while focused in Editor / Browser / Password Manager)
    WS->>Daemon: kEventHotKeyPressed (< 1ms)
    alt Visor PID Not Yet Spawned (Cold Start / Self-Heal)
        Daemon->>Daemon: Save frontmostApplication as previousApp & set spawnInFlight
        Daemon->>Visor: Spawn NSTask (--always-new-process --class ...quick)
        Visor->>Visor: gui-startup -> 100%x45% top of screens().active + AlwaysOnTop
    else Visor PID Warm & Hidden (Steady-State Presses)
        Daemon->>Daemon: Save frontmostApplication as previousApp
        Daemon->>Visor: [visor unhide] + [visor activate] (~2-4ms IPC)
        Visor->>Visor: window-focus-changed -> snap to active display top edge
    else Visor Currently Active (Idempotent Toggle Off)
        Daemon->>Visor: [visor hide]
        Daemon->>Regular: [previousApp activate] (if distinct from visor PID)
    end
    User->>Regular: Clicks any other window while Visor is open
    WS->>Daemon: NSWorkspaceDidActivateApplicationNotification
    Daemon->>Visor: Auto-hide ([visor hide]), PTY session stays warm in RAM
```

### Key Engineering Properties of `terminal-o1-daemon`

1. **Zero-Permission, `SecureEventInput`-Safe Global Hook:** Uses Carbon `RegisterEventHotKey` (`GetApplicationEventTarget()`) inside an `NSApplicationActivationPolicyAccessory` agent (zero Dock icon, zero menu bar icon, `0.0%` idle CPU), supporting all 15 verified `CandidateChord` bindings in `kChordTable`.
2. **Strict PID Isolation from Regular WezTerm Windows (`--backend wezterm`):** Supervises the exact `NSTask.processIdentifier` of the `--always-new-process --class org.wezfurlong.wezterm.quick` child (with a `spawnInFlight` guard during initial `WindowServer` check-in). Hiding or toggling the Quick Terminal never hides normal `WezTerm.app` windows, and `⌘-Tab`bing to regular `WezTerm` windows never unhides the Quick Terminal.
3. **Pure Verified C State Machine:** Both `o1_decide_hotkey_action` and `o1_decide_focus_change` in [src/terminal_o1_daemon.m](src/terminal_o1_daemon.m) are pure deterministic transition functions verified by `--self-test` and mirrored in Lean 4 and Z3.
4. **Pluggable Multi-Terminal Modes & Isolation Semantics:**
   - `--backend wezterm` *(default)*: Isolated `wezterm-gui` visor supervision (`isolatedFromRegular = true`).
   - `--backend app --bundle-id <CFBundleIdentifier>`: Whole-bundle toggle + auto-hide for `io.alacritty`, `net.kovidgoyal.kitty`, `com.apple.Terminal`, etc. Because macOS `NSRunningApplication` `[hide]` / `[unhide]` operates on the entire `.app` bundle PID (`isolatedFromRegular = false`), toggling off or losing focus hides **all** open windows of that terminal application together (and unhiding restores them together).
   - `--backend command --exec <cmd>`: Custom non-login `/bin/sh -c` RPC/CLI trigger with `/dev/null` `stdin`.

---

## 4. Terminal-Agnostic Formal Verification (Lean 4 & Z3)

All formal specifications live in `formal/` under the **`TerminalO1`** namespace (`leanprover/lean4:v4.36.0`, zero external Lake dependencies, zero `sorry` or custom axioms):
- [TerminalO1/Spec.lean](formal/TerminalO1/Spec.lean) — Defines `TerminalBackendSpec` (including `joinsAllDesktopSpaces`, `isolatedFromRegular`, and `preservesSessionOnHide`), `MacState` (tracking `previousFocus`, `activeSpace`, `visorSpace`, and `visorVisible`), `WellFormedFocusSpace`, `stepTerminalHotkey`, `stepTerminalFocusLoss`, `stepCmdTabRegularWindow`, non-vacuity witness `session_not_preserved_when_ephemeral`, lock-screen safety `lock_screen_safe_for_all_backends`, and three tiered contracts:
  - **`SatisfiesSameDesktopAndSecureO1`**: $k = 1$, `0ms` animation, zero Space switch, warm PTY retention, and `SecureEventInput` resilience on the visor's Desktop Space (covering all single-Desktop setups).
  - **`SatisfiesDesktopAndSecureO1`**: Strengthens Tier 1 across **all** Mission Control Desktop Spaces (`joinsAllDesktopSpaces = true`).
  - **`SatisfiesUniversalFullScreenO1`**: Strengthens Tier 2 to also require zero-Space-switch in-place overlay over macOS Native Full-Screen Spaces.
- [TerminalO1/Backends.lean](formal/TerminalO1/Backends.lean) — Machine-checked proofs across all 6 backend models (`iterm2NativeBackend`, `ghosttyNativeBackend`, `weztermStockBackend`, `weztermCarbonBridgeBackend`, `weztermPatchedNSPanelBackend`, and `genericAppBundleBackend`):
  - `wezterm_stock_cannot_invoke_when_unfocused`
  - `wezterm_bridge_satisfies_same_desktop_and_secure_o1` & `wezterm_bridge_all_desktops_satisfies_desktop_and_secure_o1`
  - `wezterm_bridge_cross_desktop_switches_space` & `wezterm_bridge_fullscreen_swooshes_space`
  - `wezterm_bridge_cmd_tab_and_autohide` & `cmd_tab_respects_no_autohide`
  - `wezterm_bridge_roundtrip_toggle_restores_desktop_focus` & `wezterm_bridge_toggle_off_self_prev_safe`
  - `iterm2_satisfies_universal_fullscreen_o1` & `iterm2_roundtrip_toggle_restores_any_space_focus`
  - `wezterm_patched_satisfies_universal_fullscreen_o1`
  - `ghostty_eventtap_blocked_by_secure_input`
  - `generic_app_bundle_summons_k1_but_not_isolated`
- [TerminalO1/CollisionSpace.lean](formal/TerminalO1/CollisionSpace.lean) & [TerminalO1/ReferenceHosts.lean](formal/TerminalO1/ReferenceHosts.lean) — Proves ECMA-48 / ASCII C0 evasion (`inTraditionalCtrlC0Domain`, `ascii_c0_matches_ctrl_domain`), universal zero-collision optimality across all $2^{17}$ `HostEnv` states (`ctrl_semicolon_globally_optimal`, `ctrl_semicolon_strictly_unique_under_macos_defaults`), and strict `<` uniqueness on static reference profiles `canonicalDevHost` and `minimalMacHost`.
- [verify_o1.smt2](formal/verify_o1.smt2) & [verify_z3.py](formal/verify_z3.py) — Independent SMT-LIB2 proofs/witnesses plus a 100% hermetic Python Z3 suite proving multi-backend summon, round-trip toggle-off restoration, process isolation, and symbolic optimality/strict-uniqueness across all $2^{17} = 131{,}072$ symbolic `HostEnv` states.

---

## 5. Host-Parametric Shortcut Collision Space (15-Chord Audit)

Evaluating the 15 candidate chords on the canonical full-stack developer workstation profile (`canonicalDevHost` in [TerminalO1/ReferenceHosts.lean](formal/TerminalO1/ReferenceHosts.lean): `iTerm2`, `WezTerm`, `Ghostty`, `VS Code / Cursor / VSCodium`, `Zed`, `Sublime Text`, `Xcode`, DAWs, password managers with `SecureEventInput`, browsers, `tmux`, and default macOS Symbolic HotKeys; inspect your own Mac read-only via `make probe`) yields:

| Rank | Chord | Hard | Soft | Ergo | Score | Collision Details |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **1** | **`Ctrl + ;`** *(Primary)* | **0** | **0** | **1** | **1** | **None — ASCII `0x3B` non-C0 home-row blind spot** |
| **2** | **`Ctrl + '`** *(Secondary)* | **0** | **0** | **2** | **2** | **None — ASCII `0x27` non-C0 blind spot (ideal if running 2 backends simultaneously)** |
| **3** | `` Ctrl + Opt + ` `` | 0 | 0 | 3 | 3 | None (3-key chord) |
| **4** | `Ctrl + Shift + ;` | 0 | 0 | 3 | 3 | None (3-key chord) |
| 5 | `Ctrl + \` | 0 | 1 | 2 | 12 | POSIX TTY `SIGQUIT` (`^\`, `0x1C`) |
| 6 | `` Opt + ` `` | 0 | 1 | 2 | 12 | macOS `Option` dead-key grave accent |
| 7 | `Ctrl + Shift + Space` | 0 | 1 | 3 | 13 | **WezTerm** built-in `QuickSelect` mode (`SHIFT\|CTRL + Space`) |
| 8 | `F12` | 0 | 1 | 4 | 14 | Browser DevTools + MacBook `Fn` layer |
| 9 | `Ctrl + K` | 0 | 2 | 1 | 21 | ASCII C0 (`0x0B`) + Cocoa `StandardKeyBinding.dict` kill-line |
| 10 | `Opt + Space` | 0 | 2 | 1 | 21 | Cocoa `U+00A0` non-breaking space + DAW transport play-from-selection (hard conflict if Raycast/Alfred claims `Opt + Space`) |
| 11 | `` Ctrl + ` `` | 0 | 4 | 2 | 42 | Shadows `VS Code / Cursor / VSCodium`, `Zed`, `Sublime Text`, and `Ghostty` |
| 12–15 | `` Cmd + ` ``, `Cmd + Space`, `Ctrl + Opt + Space`, `Ctrl + Space` | **1** | 0–2 | 1–3 | 1001–1021 | **Hard block:** macOS `WindowServer` Symbolic HotKeys (#27, #64, #61, #60) |

---

## 6. Installation & Configuration Guides

> [!IMPORTANT]
> Carbon `RegisterEventHotKey` bindings are **exclusive per chord** (`eventHotKeyExistsErr = -9878`). If you activate **both** WezTerm and iTerm2 Quick Terminals simultaneously, keep one on **`Ctrl + ;`** (`CHORD=ctrl_semicolon`) and install the second on **`Ctrl + '`** (`CHORD=ctrl_quote`).

### Backend A: WezTerm (`terminal-o1-daemon` + `wezterm-quick.lua`)

1. **Build the native daemon from source:**
   ```zsh
   make build
   ```
2. **Test interactively in the foreground (optional):**
   ```zsh
   ./bin/terminal-o1-daemon --backend wezterm --chord ctrl_semicolon
   ```
   Focus another app and press **`Ctrl + ;`** to summon and toggle off the isolated WezTerm visor.
3. **Install & enable automatic startup at macOS Login (`LaunchAgent`):**
   ```zsh
   make install-wezterm CHORD=ctrl_semicolon
   ```
   This installs `~/.local/bin/terminal-o1-daemon` (`PREFIX ?= $(HOME)/.local`), copies `wezterm-quick.lua` to `~/.config/terminal-o1/wezterm-quick.lua`, creates `~/Library/Logs/terminal-o1/` with `0700` permissions, renders `~/Library/LaunchAgents/com.user.terminal-o1.wezterm.plist` via Python `plistlib` (using [launchagent.plist.template](backends/wezterm/launchagent.plist.template)), and bootstraps the LaunchAgent via `launchctl`.
   - **Uninstall cleanly:** `make uninstall-wezterm`
   - **Manual fallback unload/remove:**
     ```zsh
     launchctl bootout "gui/$(id -u)/com.user.terminal-o1.wezterm" 2>/dev/null || true; rm -f "$HOME/Library/LaunchAgents/com.user.terminal-o1.wezterm.plist"
     ```
4. **Optional theme/font overrides:** Create `~/.config/wezterm/quick-overrides.lua` returning `function(config) ... end` (syntax or runtime errors in `quick-overrides.lua` are logged via `wezterm.log_error` without breaking visor startup).

### Backend B: iTerm2 (Native Dedicated Hotkey Profile)

1. **Add `/Applications/iTerm.app` to Login Items:** `System Settings > General > Login Items & Extensions > Open at Login (+)`.
2. **Keep `iTerm.app` resident when regular windows close:**
   - If `iTerm2` is running: **iTerm2 > Settings (`⌘,`) > General > Closing** $\rightarrow$ uncheck *"Quit when all windows are closed"*, check *"Confirm 'Quit iTerm2 (⌘Q)'"*.
   - Or while `iTerm2` is quit:
     ```zsh
     defaults write com.googlecode.iterm2 QuitWhenAllWindowsClosed -bool false
     defaults write com.googlecode.iterm2 PromptOnQuit -bool true
     ```
3. **Install or uninstall the hot-reloaded Dynamic Profile:**
   ```zsh
   make install-iterm2 CHORD=ctrl_semicolon

   # Remove Dynamic Profile:
   make uninstall-iterm2
   ```

### Backend C: Other macOS Terminals (`Alacritty`, `kitty`, `Terminal.app`)

```zsh
make build
./bin/terminal-o1-daemon --backend app --bundle-id io.alacritty --chord ctrl_semicolon
```
*(Reminder: `--backend app` hides and unhides the entire target `.app` bundle together rather than isolating a separate visor window class.)*

---

## 7. Verification Suite

```zsh
make probe   # Read-only host collision report across all 15 candidate chords
make test    # Native daemon self-test, CLI/Lua/plist/JSON validation, Z3 suite & Lean hygiene audit
make z3      # Pure SMT-LIB2 (z3 formal/verify_o1.smt2) + hermetic symbolic Z3 (formal/verify_z3.py)
make lean    # Lean 4 (v4.36.0) kernel verification of all TerminalO1 modules (formal/)
```
