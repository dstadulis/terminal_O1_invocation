# Terminal-Agnostic $O(1)$ Global Quick Terminal (`WezTerm` & `iTerm2`)

Engineering design, Mach-O binary assessment, native macOS Carbon implementation, and machine-checked **Lean 4** + **Z3** formal verification for **$O(1)$ (`k = 1` chord, `0ms` animation) Global Quick Terminal** invocation on macOS—comparable to [Ghostty's Quick Terminal (`toggle_quick_terminal`)](https://github.com/ghostty-org/ghostty/discussions/3610#discussioncomment-11680655), without requiring macOS Accessibility permissions and while remaining resilient to `SecureEventInput`.

- **Full engineering design, multi-backend trade-offs & formal architecture:** [DESIGN.md](DESIGN.md)
- **Lean 4 (`v4.36.0`) & Z3 formal verification suite:** [formal/TerminalO1.lean](formal/TerminalO1.lean), [formal/verify_o1.smt2](formal/verify_o1.smt2), [formal/verify_z3.py](formal/verify_z3.py)

## Backend Support Summary

| Backend | Mechanism | Default Chord | `SecureEventInput` Safe? | Accessibility Needed? | Regular Window Isolation | Artifacts |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **`WezTerm`** *(Implemented)* | Native Carbon daemon + isolated `--class` visor | `Ctrl + ;` | **Yes** | **No** | **Yes** (`--always-new-process --class`) | [terminal_o1_daemon.m](src/terminal_o1_daemon.m), [wezterm-quick.lua](backends/wezterm/wezterm-quick.lua), [launchagent.plist.template](backends/wezterm/launchagent.plist.template) |
| **`iTerm2`** *(Configured)* | Built-in Dedicated Hotkey Window | `Ctrl + ;` | **Yes** | **No** | **Yes** (Dedicated Hotkey Profile) | [iterm2-quick-terminal.json](backends/iterm2/iterm2-quick-terminal.json) |
| **`Alacritty` / `kitty` / `Terminal.app`** | Native Carbon daemon (`--backend app`) | `Ctrl + ;` | **Yes** | **No** | **No** *(whole-app hide/unhide)* | `./bin/terminal-o1-daemon --backend app --bundle-id <id>` |

> [!NOTE]
> macOS Carbon `RegisterEventHotKey` bindings are exclusive per chord (`eventHotKeyExistsErr = -9878` if already claimed). Activate one backend on `Ctrl + ;` (`ctrl_semicolon`), or pass `CHORD=ctrl_quote` / `--chord ctrl_quote` (`Ctrl + '`, Rank #2 zero-collision chord) to run two backends side-by-side.

---

## Installation: WezTerm

Stock `WezTerm` includes no global hotkey listener in `wezterm-gui`. Building and installing `terminal-o1-daemon` paired with [wezterm-quick.lua](backends/wezterm/wezterm-quick.lua) supervises an isolated `org.wezfurlong.wezterm.quick` visor (`< 5ms` warm hide/unhide, 45% top-of-screen visor, automatic hide on focus loss, and immediate focus restoration on toggle-off, leaving regular `WezTerm` windows untouched).

### Automated Install & Uninstall (`Makefile`)

```zsh
# 1. Compile the native Objective-C Carbon daemon (./bin/terminal-o1-daemon)
make build

# 2. Optional interactive foreground test before installing LaunchAgent:
./bin/terminal-o1-daemon --backend wezterm --chord ctrl_semicolon

# 3. Install binary (~/.local/bin), config (~/.config/terminal-o1/wezterm-quick.lua),
#    0700 log dir (~/Library/Logs/terminal-o1/), and LaunchAgent, then load at login:
make install-wezterm CHORD=ctrl_semicolon

# Uninstall LaunchAgent, installed binary, and config cleanly:
make uninstall-wezterm
```

### Manual Fallback Commands

If you prefer rendering and loading the LaunchAgent manually from a local build:

```zsh
make build
mkdir -p "$HOME/Library/LaunchAgents"
mkdir -m 0700 -p "$HOME/Library/Logs/terminal-o1"

python3 scripts/probe_host_and_generate.py \
  --chord ctrl_semicolon \
  --daemon-bin "$PWD/bin/terminal-o1-daemon" \
  --wezterm-config "$PWD/backends/wezterm/wezterm-quick.lua" \
  --log-dir "$HOME/Library/Logs/terminal-o1" \
  --write-wezterm-plist "$HOME/Library/LaunchAgents/com.user.terminal-o1.wezterm.plist"

launchctl bootout "gui/$(id -u)/com.user.terminal-o1.wezterm" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.user.terminal-o1.wezterm.plist"
```

- **Manual Uninstall:**
  ```zsh
  launchctl bootout "gui/$(id -u)/com.user.terminal-o1.wezterm" 2>/dev/null || true; rm -f "$HOME/Library/LaunchAgents/com.user.terminal-o1.wezterm.plist"
  ```
- **Daemon Logs:** Written exclusively to `~/Library/Logs/terminal-o1/wezterm.out.log` and `~/Library/Logs/terminal-o1/wezterm.err.log` (`0700` directory permissions).
- **Multi-Desktop Spaces Tip:** Because stock `wezterm-gui` omits `setCollectionBehavior:` (`NSWindowCollectionBehaviorDefault`), unhiding a warm visor across distinct Mission Control Desktop Spaces switches back to the visor's creation Desktop unless you right-click the visor's Dock icon while visible and choose **Options -> Assign To -> All Desktops** (see [DESIGN.md](DESIGN.md) §2 for details and multi-monitor `screens().active` behavior).

---

## Installation: iTerm2

1. **Open at Login:** Add `/Applications/iTerm.app` under **macOS System Settings > General > Login Items & Extensions > Open at Login (`+`)**.
2. **Keep `iTerm.app` Resident When Regular Windows Close:**
   - If `iTerm2` is **running**: **iTerm2 > Settings (`⌘,`) > General > Closing** $\rightarrow$ uncheck *"Quit when all windows are closed"*, check *"Confirm 'Quit iTerm2 (⌘Q)'"*.
   - If `iTerm2` is **not running**:
     ```zsh
     defaults write com.googlecode.iterm2 QuitWhenAllWindowsClosed -bool false
     defaults write com.googlecode.iterm2 PromptOnQuit -bool true
     ```
3. **Install or Uninstall Dynamic Profile (`iTerm2` hot-reloads immediately):**
   ```zsh
   make install-iterm2 CHORD=ctrl_semicolon

   # Uninstall iTerm2 Dynamic Profile:
   make uninstall-iterm2
   ```
   *(Manual fallback: copy [backends/iterm2/iterm2-quick-terminal.json](backends/iterm2/iterm2-quick-terminal.json) to `$HOME/Library/Application Support/iTerm2/DynamicProfiles/iterm2-quick-terminal.json`, and remove it with `rm -f "$HOME/Library/Application Support/iTerm2/DynamicProfiles/iterm2-quick-terminal.json"`.)*

---

## Generic macOS `.app` Mode (`--backend app`)

For terminals without isolated visor process flags (`Alacritty`, `kitty`, `Terminal.app`), `terminal-o1-daemon --backend app --bundle-id <CFBundleIdentifier>` provides `k = 1` Carbon hotkey summon/toggle and focus-loss auto-hide. Note that `--backend app` operates at whole-application granularity (`[NSRunningApplication hide]` / `[unhide]`), so hiding or unhiding the terminal affects all open windows of that `.app` bundle together.

---

## Run Formal Proofs, Host Audit & Automated Tests

```zsh
make probe   # Read-only host shortcut collision audit across all 15 candidate chords
make test    # Builds daemon & runs C self-tests, CLI/plist/JSON checks, Z3 suite & Lean hygiene audit
make z3      # Runs pure SMT-LIB2 (z3 formal/verify_o1.smt2) & hermetic symbolic Python Z3 proofs
make lean    # Runs Lean 4 (v4.36.0) kernel verification across formal/TerminalO1*
```
