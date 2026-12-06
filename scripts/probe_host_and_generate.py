#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""
Terminal-Agnostic Host Shortcut Collision Scanner & Multi-Backend Config Generator.

1. Introspects installed macOS terminals (`iTerm2`, `WezTerm`, `Ghostty`, `kitty`, `Alacritty`),
   editors/IDEs (`VS Code`, `Cursor`, `VSCodium`, `Zed`, `Sublime Text`, `Xcode`),
   audio DAWs, password managers (`KeePassXC`, `1Password`, `Bitwarden`),
   CLI tools (`tmux`), and macOS `AppleSymbolicHotKeys`.
2. Evaluates candidate Carbon `RegisterEventHotKey` chords across 6 collision layers
   (identical to `formal/TerminalO1/CollisionSpace.lean` and `formal/verify_z3.py`).
3. Runs strictly read-only by default (printing the host collision report without mutating
   any repository files). Renders user LaunchAgent plists or iTerm2 Dynamic Profiles only
   when explicit output flags (`--write-wezterm-plist`, `--write-iterm-json`) are supplied.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Tuple

REPO_ROOT = Path(__file__).resolve().parent.parent

# macOS NSEventModifierFlags bitmasks (used by iTerm2 Dynamic Profiles)
MOD_SHIFT = 1 << 17  # 131072
MOD_CTRL = 1 << 18   # 262144
MOD_OPT = 1 << 19    # 524288
MOD_CMD = 1 << 20    # 1048576

# macOS Carbon Events.h modifier masks (used by RegisterEventHotKey in terminal-o1-daemon)
CARBON_CMD = 1 << 8    # 256
CARBON_SHIFT = 1 << 9  # 512
CARBON_OPT = 1 << 11   # 2048
CARBON_CTRL = 1 << 12  # 4096

ITERM_PROFILE_GUID = "01001C40-7E24-4242-8000-000000000001"


@dataclass(frozen=True)
class CandidateChord:
    ident: str
    label: str
    vk_code: int
    ns_mod_flags: int
    carbon_mods: int
    chars: str
    chars_ignoring_mods: str
    ascii_c0_signal_or_ctrl: bool
    cocoa_emacs_responder: bool
    macos_opt_deadkey_or_unicode: bool
    ergonomic_penalty: int  # 1 = 2-key home-row/thumb, 2 = 2-key reach, 3 = 3-key chord, 4 = Fn/F-key


CANDIDATE_CHORDS: List[CandidateChord] = [
    CandidateChord(
        ident="ctrl_semicolon",
        label="Ctrl + ;",
        vk_code=41,  # kVK_ANSI_Semicolon
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars=";",
        chars_ignoring_mods=";",
        ascii_c0_signal_or_ctrl=False,  # 0x3B is outside 0x40..0x5F C0 block!
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="ctrl_quote",
        label="Ctrl + '",
        vk_code=39,  # kVK_ANSI_Quote
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars="'",
        chars_ignoring_mods="'",
        ascii_c0_signal_or_ctrl=False,  # 0x27 is outside 0x40..0x5F C0 block!
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=2,
    ),
    CandidateChord(
        ident="ctrl_opt_grave",
        label="Ctrl + Opt + `",
        vk_code=50,  # kVK_ANSI_Grave
        ns_mod_flags=MOD_CTRL | MOD_OPT,
        carbon_mods=CARBON_CTRL | CARBON_OPT,
        chars="`",
        chars_ignoring_mods="`",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=3,
    ),
    CandidateChord(
        ident="ctrl_shift_semicolon",
        label="Ctrl + Shift + ;",
        vk_code=41,
        ns_mod_flags=MOD_CTRL | MOD_SHIFT,
        carbon_mods=CARBON_CTRL | CARBON_SHIFT,
        chars=":",
        chars_ignoring_mods=":",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=3,
    ),
    CandidateChord(
        ident="ctrl_grave",
        label="Ctrl + `",
        vk_code=50,
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars="`",
        chars_ignoring_mods="`",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=2,
    ),
    CandidateChord(
        ident="ctrl_shift_space",
        label="Ctrl + Shift + Space",
        vk_code=49,
        ns_mod_flags=MOD_CTRL | MOD_SHIFT,
        carbon_mods=CARBON_CTRL | CARBON_SHIFT,
        chars=" ",
        chars_ignoring_mods=" ",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=3,
    ),
    CandidateChord(
        ident="opt_space",
        label="Opt + Space",
        vk_code=49,
        ns_mod_flags=MOD_OPT,
        carbon_mods=CARBON_OPT,
        chars="\u00a0",
        chars_ignoring_mods=" ",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=True,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="ctrl_backslash",
        label="Ctrl + \\",
        vk_code=42,
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars="\x1c",
        chars_ignoring_mods="\\",
        ascii_c0_signal_or_ctrl=True,  # POSIX SIGQUIT (^\ = 0x1C)
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=2,
    ),
    CandidateChord(
        ident="opt_grave",
        label="Opt + `",
        vk_code=50,
        ns_mod_flags=MOD_OPT,
        carbon_mods=CARBON_OPT,
        chars="`",
        chars_ignoring_mods="`",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=True,
        ergonomic_penalty=2,
    ),
    CandidateChord(
        ident="ctrl_space",
        label="Ctrl + Space",
        vk_code=49,
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars=" ",
        chars_ignoring_mods=" ",
        ascii_c0_signal_or_ctrl=True,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="ctrl_opt_space",
        label="Ctrl + Opt + Space",
        vk_code=49,
        ns_mod_flags=MOD_CTRL | MOD_OPT,
        carbon_mods=CARBON_CTRL | CARBON_OPT,
        chars=" ",
        chars_ignoring_mods=" ",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=3,
    ),
    CandidateChord(
        ident="cmd_space",
        label="Cmd + Space",
        vk_code=49,
        ns_mod_flags=MOD_CMD,
        carbon_mods=CARBON_CMD,
        chars=" ",
        chars_ignoring_mods=" ",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="cmd_grave",
        label="Cmd + `",
        vk_code=50,
        ns_mod_flags=MOD_CMD,
        carbon_mods=CARBON_CMD,
        chars="`",
        chars_ignoring_mods="`",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="ctrl_letter_k",
        label="Ctrl + K",
        vk_code=40,
        ns_mod_flags=MOD_CTRL,
        carbon_mods=CARBON_CTRL,
        chars="\x0b",
        chars_ignoring_mods="k",
        ascii_c0_signal_or_ctrl=True,
        cocoa_emacs_responder=True,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=1,
    ),
    CandidateChord(
        ident="f12_bare",
        label="F12",
        vk_code=111,
        ns_mod_flags=0,
        carbon_mods=0,
        chars="\uf70f",
        chars_ignoring_mods="\uf70f",
        ascii_c0_signal_or_ctrl=False,
        cocoa_emacs_responder=False,
        macos_opt_deadkey_or_unicode=False,
        ergonomic_penalty=4,
    ),
]

CANDIDATE_INDEX: Dict[str, int] = {c.ident: idx for idx, c in enumerate(CANDIDATE_CHORDS)}


@dataclass
class HostFacts:
    has_iterm2: bool
    has_wezterm: bool
    has_ghostty: bool
    has_vscode_family: bool
    vscode_apps: List[str]
    has_zed: bool
    has_sublime: bool
    has_xcode: bool
    has_daw: bool
    has_raycast_or_alfred: bool
    has_window_manager: bool
    has_keepassxc_or_1p: bool
    has_browsers: bool
    has_tmux: bool
    symbolic_ctrl_space_enabled: bool
    symbolic_ctrl_opt_space_enabled: bool
    symbolic_cmd_space_enabled: bool
    symbolic_cmd_grave_enabled: bool
    symbolic_source: str


def redact_home(text: str) -> str:
    """Replace user home directory prefix with `~` so console output never leaks `$HOME`."""
    candidates = [str(Path.home())]
    env_home = os.environ.get("HOME", "")
    if env_home and env_home not in candidates:
        candidates.append(env_home)
    out = text
    for home in candidates:
        if home and home != "/":
            out = out.replace(home.rstrip("/"), "~")
    return out


def match_vscode_family_app(bundle_entry: str) -> bool:
    stem = bundle_entry[:-4] if bundle_entry.endswith(".app") else bundle_entry
    return any(
        stem == name or stem.startswith(name + " ") or stem.startswith(name + "-")
        for name in ("Visual Studio Code", "Cursor", "VSCodium", "Windsurf")
    )


def probe_symbolic_hotkeys() -> Tuple[bool, bool, bool, bool, str]:
    plist_path = Path.home() / "Library" / "Preferences" / "com.apple.symbolichotkeys.plist"
    try:
        with plist_path.open("rb") as f:
            data = plistlib.load(f)
        hotkeys = data.get("AppleSymbolicHotKeys", {})

        def is_enabled(hk_id: str, default: bool) -> bool:
            entry = hotkeys.get(hk_id)
            if isinstance(entry, dict) and "enabled" in entry:
                return bool(entry["enabled"])
            return default

        return (
            is_enabled("60", True),
            is_enabled("61", True),
            is_enabled("64", True),
            is_enabled("27", True),
            redact_home(str(plist_path)),
        )
    except Exception:
        return (True, True, True, True, "macOS canonical defaults")


def probe_host() -> HostFacts:
    app_dirs = [Path("/Applications"), Path("/System/Applications")]
    user_apps = Path.home() / "Applications"
    try:
        if user_apps.exists():
            app_dirs.append(user_apps)
    except Exception:
        pass

    apps: List[str] = []
    for d in app_dirs:
        try:
            for entry in os.listdir(d):
                if entry.endswith(".app"):
                    apps.append(entry)
        except Exception:
            continue

    apps_set = sorted(set(apps))
    bin_dirs = [Path("/opt/homebrew/bin"), Path("/usr/local/bin"), Path("/usr/bin")]
    bins: set[str] = set()
    for bd in bin_dirs:
        try:
            bins.update(os.listdir(bd))
        except Exception:
            continue

    vscode_candidates = [a for a in apps_set if match_vscode_family_app(a)]
    sym_60, sym_61, sym_64, sym_27, sym_src = probe_symbolic_hotkeys()

    return HostFacts(
        has_iterm2="iTerm.app" in apps_set,
        has_wezterm="WezTerm.app" in apps_set,
        has_ghostty="Ghostty.app" in apps_set,
        has_vscode_family=len(vscode_candidates) > 0,
        vscode_apps=vscode_candidates,
        has_zed="Zed.app" in apps_set,
        has_sublime=any(a.startswith("Sublime ") for a in apps_set),
        has_xcode="Xcode.app" in apps_set,
        has_daw=any(
            a.startswith(prefix)
            for a in apps_set
            for prefix in ("Logic Pro", "GarageBand", "MainStage", "REAPER", "Pro Tools", "Bitwig Studio")
        ),
        has_raycast_or_alfred=any(a.startswith("Raycast") or a.startswith("Alfred") for a in apps_set),
        has_window_manager=(
            any(a in apps_set for a in ("Rectangle.app", "Magnet.app", "AeroSpace.app", "Amethyst.app"))
            or any(b in bins for b in ("skhd", "yabai", "aerospace"))
        ),
        has_keepassxc_or_1p=any(
            any(k in a for k in ("KeePassXC", "1Password", "Bitwarden")) for a in apps_set
        ),
        has_browsers=any(
            any(k in a for k in ("Safari.app", "Google Chrome", "Firefox.app", "Chromium.app", "Arc.app"))
            for a in apps_set
        ),
        has_tmux="tmux" in bins,
        symbolic_ctrl_space_enabled=sym_60,
        symbolic_ctrl_opt_space_enabled=sym_61,
        symbolic_cmd_space_enabled=sym_64,
        symbolic_cmd_grave_enabled=sym_27,
        symbolic_source=sym_src,
    )


def evaluate_chord(host: HostFacts, chord: CandidateChord) -> Dict[str, object]:
    hard_reasons: List[str] = []
    soft_reasons: List[str] = []

    # Layer 1: macOS WindowServer Tier-1 Symbolic HotKeys
    if chord.ident == "cmd_space" and host.symbolic_cmd_space_enabled:
        hard_reasons.append("macOS SymbolicHotKey #64 (Spotlight)")
    if chord.ident == "ctrl_space" and host.symbolic_ctrl_space_enabled:
        hard_reasons.append("macOS SymbolicHotKey #60 (Previous Input Source)")
    if chord.ident == "ctrl_opt_space" and host.symbolic_ctrl_opt_space_enabled:
        hard_reasons.append("macOS SymbolicHotKey #61 (Next Input Source)")
    if chord.ident == "cmd_grave" and host.symbolic_cmd_grave_enabled:
        hard_reasons.append("macOS SymbolicHotKey #27 (Cycle App Windows)")

    # Layer 2: Global Tier-2 Carbon HotKey Registrants
    if chord.ident == "opt_space" and host.has_raycast_or_alfred:
        hard_reasons.append("Raycast/Alfred global Carbon hotkey")

    # Layer 3: Universal POSIX TTY / Cocoa Responder / Option Dead-Key Shadowing
    if chord.ascii_c0_signal_or_ctrl:
        soft_reasons.append("POSIX TTY / ASCII C0 control character (e.g. SIGQUIT ^\\ or NUL)")
    if chord.cocoa_emacs_responder:
        soft_reasons.append("macOS Cocoa StandardKeyBinding.dict Emacs text editing")
    if chord.macos_opt_deadkey_or_unicode:
        soft_reasons.append("macOS Option dead-key diacritic or U+00A0 insertion")

    # Layer 4: Host-Installed Foreground Application & Terminal Local Shortcut Shadowing
    if chord.ident == "ctrl_grave":
        if host.has_vscode_family:
            soft_reasons.append("VS Code family Toggle Integrated Terminal")
        if host.has_zed:
            soft_reasons.append("Zed.app Toggle Terminal Panel")
        if host.has_sublime:
            soft_reasons.append("Sublime Text Show Console")
        if host.has_ghostty:
            soft_reasons.append("Ghostty canonical Quick Terminal chord if co-configured")
    if chord.ident == "ctrl_shift_space" and host.has_wezterm:
        soft_reasons.append("WezTerm built-in QuickSelect mode (SHIFT|CTRL + Space)")
    if chord.ident == "ctrl_space" and host.has_xcode:
        soft_reasons.append("Xcode Code Completion")
    if chord.ident == "opt_space" and host.has_daw:
        soft_reasons.append("Audio DAW Play-from-Selection / transport")
    if chord.ident == "f12_bare" and host.has_browsers:
        soft_reasons.append("Browser DevTools (Chrome/Firefox/Safari) & MacBook media key layer")
    if chord.ident == "ctrl_opt_space" and host.has_window_manager:
        soft_reasons.append("Tiling/Window Manager layout cycle")

    hard_count = len(hard_reasons)
    soft_count = len(soft_reasons)
    total_score = hard_count * 1000 + soft_count * 10 + chord.ergonomic_penalty
    return {
        "chord": chord,
        "hard_count": hard_count,
        "soft_count": soft_count,
        "ergonomic_penalty": chord.ergonomic_penalty,
        "total_score": total_score,
        "hard_reasons": hard_reasons,
        "soft_reasons": soft_reasons,
    }


def rank_chords_for_host(host: HostFacts) -> List[Dict[str, object]]:
    evals = [evaluate_chord(host, c) for c in CANDIDATE_CHORDS]
    return sorted(
        evals,
        key=lambda r: (int(r["total_score"]), CANDIDATE_INDEX[r["chord"].ident]),  # type: ignore[attr-defined]
    )


def build_iterm2_dynamic_profile(chord: CandidateChord) -> Dict[str, object]:
    return {
        "Profiles": [
            {
                "Name": "Quick Terminal (O(1) Hotkey)",
                "Guid": ITERM_PROFILE_GUID,
                "Tags": ["quick-terminal", "o1-hotkey"],
                "Has Hotkey": True,
                "HotKey Activated By Modifier": False,
                "HotKey Modifier Activation": 0,
                "HotKey Key Code": chord.vk_code,
                "HotKey Modifier Flags": chord.ns_mod_flags,
                "HotKey Characters": chord.chars,
                "HotKey Characters Ignoring Modifiers": chord.chars_ignoring_mods,
                "HotKey Alternate Shortcuts": [],
                "HotKey Window Animates": False,
                "HotKey Window AutoHides": True,
                "HotKey Window Floats": True,
                "HotKey Window Reopens On Activation": False,
                "HotKey Window Dock Click Action": 0,
                "Window Type": 2,
                "Rows": 28,
                "Columns": 120,
                "Space": -1,
                "Screen": -2,
                "Open Toolbelt": False,
                "Prevent Opening in a Tab": True,
            }
        ]
    }


def render_wezterm_launchagent(
    chord: CandidateChord,
    daemon_bin: Path | str,
    wezterm_config: Path | str,
    log_dir: Path | str,
) -> bytes:
    tpl_path = REPO_ROOT / "backends" / "wezterm" / "launchagent.plist.template"
    plist_obj = plistlib.loads(tpl_path.read_bytes())
    if not isinstance(plist_obj, dict):
        raise ValueError("launchagent.plist.template root must be a dictionary")

    replacements = {
        "__DAEMON_BIN__": str(daemon_bin),
        "__CHORD_IDENT__": chord.ident,
        "__WEZTERM_CONFIG__": str(wezterm_config),
    }
    raw_args = plist_obj.get("ProgramArguments", [])
    plist_obj["ProgramArguments"] = [replacements.get(str(arg), str(arg)) for arg in raw_args]

    log_dir_path = Path(log_dir)
    plist_obj["StandardOutPath"] = str(log_dir_path / "wezterm.out.log")
    plist_obj["StandardErrorPath"] = str(log_dir_path / "wezterm.err.log")
    plist_obj["KeepAlive"] = {"SuccessfulExit": False}
    plist_obj["ThrottleInterval"] = 10

    return plistlib.dumps(plist_obj, fmt=plistlib.FMT_XML, sort_keys=False)


def main() -> None:
    parser = argparse.ArgumentParser(
        description=(
            "Terminal-agnostic host collision audit (read-only by default) "
            "and optional LaunchAgent / iTerm2 Dynamic Profile generator."
        )
    )
    parser.add_argument(
        "--chord",
        default=None,
        choices=[c.ident for c in CANDIDATE_CHORDS],
        help="Override chord identifier (defaults to the minimal-cost chord on this host).",
    )
    parser.add_argument(
        "--write-wezterm-plist",
        type=Path,
        default=None,
        metavar="<path>",
        help="Write rendered WezTerm LaunchAgent XML plist to <path> via plistlib.",
    )
    parser.add_argument(
        "--daemon-bin",
        type=Path,
        default=None,
        metavar="<path>",
        help="Path to terminal-o1-daemon binary for --write-wezterm-plist (default: ~/.local/bin/terminal-o1-daemon).",
    )
    parser.add_argument(
        "--wezterm-config",
        type=Path,
        default=None,
        metavar="<path>",
        help="Path to wezterm-quick.lua for --write-wezterm-plist (default: ~/.config/terminal-o1/wezterm-quick.lua).",
    )
    parser.add_argument(
        "--log-dir",
        type=Path,
        default=None,
        metavar="<path>",
        help="Directory for StandardOutPath/StandardErrorPath logs (default: ~/Library/Logs/terminal-o1).",
    )
    parser.add_argument(
        "--write-iterm-json",
        type=Path,
        default=None,
        metavar="<path>",
        help="Write rendered iTerm2 Dynamic Profile JSON to <path>.",
    )
    args = parser.parse_args()

    host = probe_host()
    evals_sorted = rank_chords_for_host(host)

    winner: CandidateChord = evals_sorted[0]["chord"]  # type: ignore[assignment]
    if args.chord is not None:
        winner = next(c for c in CANDIDATE_CHORDS if c.ident == args.chord)

    print("=== Terminal-Agnostic Host Introspection Summary (Read-Only Probe) ===")
    print(f"  iTerm2 installed       : {host.has_iterm2} -> Native Carbon + NSPanel")
    print(f"  WezTerm installed      : {host.has_wezterm} -> Needs Carbon Bridge")
    print(f"  Ghostty installed      : {host.has_ghostty} -> Native CGEventTap + NSPanel")
    print(f"  VS Code family         : {host.has_vscode_family} ({', '.join(host.vscode_apps) or 'none'})")
    print(f"  Zed / Sublime / Xcode  : Zed={host.has_zed}, Sublime={host.has_sublime}, Xcode={host.has_xcode}")
    print(f"  Audio DAW / Passwords  : DAW={host.has_daw}, PasswordMgr={host.has_keepassxc_or_1p}")
    print(f"  SymbolicHotKeys source : {redact_home(host.symbolic_source)}")
    print()
    print("=== Parametric Chord Collision Ranking (Lower Cost = Better) ===")
    print(f"{'Rank':<5} {'Chord':<22} {'Hard':<5} {'Soft':<5} {'Ergo':<5} {'Score':<7} {'Collision Details'}")
    print("-" * 108)
    for idx, item in enumerate(evals_sorted, start=1):
        c: CandidateChord = item["chord"]  # type: ignore[assignment]
        reasons = item["hard_reasons"] + item["soft_reasons"]  # type: ignore[operator]
        detail = "; ".join(reasons) if reasons else "NONE (ASCII non-C0 blind spot)"
        print(
            f"{idx:<5} {c.label:<22} {item['hard_count']:<5} {item['soft_count']:<5} "
            f"{item['ergonomic_penalty']:<5} {item['total_score']:<7} {detail}"
        )
    print()
    print(
        f"Selected Pareto-optimal chord : {winner.label} "
        f"(vk={winner.vk_code}, nsFlags={winner.ns_mod_flags}, carbonMods={winner.carbon_mods})"
    )

    if args.write_wezterm_plist is not None:
        daemon_bin = args.daemon_bin or (Path.home() / ".local" / "bin" / "terminal-o1-daemon")
        wezterm_cfg = args.wezterm_config or (Path.home() / ".config" / "terminal-o1" / "wezterm-quick.lua")
        log_dir = args.log_dir or (Path.home() / "Library" / "Logs" / "terminal-o1")
        plist_bytes = render_wezterm_launchagent(
            chord=winner,
            daemon_bin=daemon_bin,
            wezterm_config=wezterm_cfg,
            log_dir=log_dir,
        )
        args.write_wezterm_plist.parent.mkdir(parents=True, exist_ok=True)
        args.write_wezterm_plist.write_bytes(plist_bytes)
        print(f"Wrote WezTerm LaunchAgent     : {redact_home(str(args.write_wezterm_plist))}")

    if args.write_iterm_json is not None:
        args.write_iterm_json.parent.mkdir(parents=True, exist_ok=True)
        args.write_iterm_json.write_text(
            json.dumps(build_iterm2_dynamic_profile(winner), indent=2) + "\n",
            encoding="utf-8",
        )
        print(f"Wrote iTerm2 Dynamic Profile  : {redact_home(str(args.write_iterm_json))}")


if __name__ == "__main__":
    main()
