#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""
End-to-End Automated Test Suite for Terminal-Agnostic O(1) Quick Terminal.

Validates:
1. Compiled Objective-C Carbon daemon (`bin/terminal-o1-daemon --self-test`, all 15 chords, & negative CLI flags)
2. Hermetic WezTerm Lua visor config validation (`HOME=<tempdir> wezterm --config-file ... show-keys`)
3. Read-only `probe_host_and_generate.py` behavior + `plistlib` LaunchAgent & iTerm2 JSON generation
   inside a temporary directory (including XML special-character path escaping such as `R&D` + `plutil -lint`)
4. iTerm2 Dynamic Profile JSON invariants (RFC 4122 hex UUID, no `"Dynamic Profile Parent Name"`)
5. Pure SMT-LIB2 (`z3 formal/verify_o1.smt2`) & Python Z3 (`formal/verify_z3.py`) formal suites with clean preflight
6. Comment-aware zero `sorry` / `axiom` audit across all Lean 4 formal proof files
7. `.gitignore` artifact/untracked-file rules when running inside a git repository
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

from probe_host_and_generate import (  # noqa: E402
    CANDIDATE_CHORDS,
    ITERM_PROFILE_GUID,
    HostFacts,
    match_vscode_family_app,
    rank_chords_for_host,
)

RFC4122_UUID_RE = re.compile(
    r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
)


def run_checked(
    cmd: list[str],
    label: str,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, cwd=REPO_ROOT, env=env, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(f"[FAIL] {label}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}\n")
        sys.exit(1)
    print(f"[PASS] {label}")
    return proc


def discover_wezterm_cli() -> Path | None:
    which_wez = shutil.which("wezterm")
    if which_wez:
        return Path(which_wez)
    for candidate in (
        Path("/Applications/WezTerm.app/Contents/MacOS/wezterm"),
        Path.home() / "Applications" / "WezTerm.app" / "Contents" / "MacOS" / "wezterm",
    ):
        if candidate.exists() and os.access(candidate, os.X_OK):
            return candidate
    return None


def strip_lean_comments_and_strings(src: str) -> str:
    """Strip nested Lean 4 `/- ... -/` block comments, `--` line comments, and string literals."""
    out: list[str] = []
    n = len(src)
    i = 0
    block_depth = 0

    while i < n:
        ch = src[i]
        two = src[i : i + 2]

        if block_depth > 0:
            if two == "/-":
                block_depth += 1
                i += 2
            elif two == "-/":
                block_depth -= 1
                i += 2
                if block_depth == 0:
                    out.append(" ")
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
            continue

        if two == "/-":
            block_depth = 1
            i += 2
            continue

        if two == "--":
            while i < n and src[i] != "\n":
                i += 1
            continue

        if ch == '"':
            out.append('""')
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                elif src[i] == '"':
                    i += 1
                    break
                else:
                    if src[i] == "\n":
                        out.append("\n")
                    i += 1
            continue

        out.append(ch)
        i += 1

    if block_depth != 0:
        raise ValueError("Unclosed Lean `/- ... -/` block comment")

    return "".join(out)


def verify_iterm_profile_dict(data: dict[str, object], expected_vk: int | None = None) -> None:
    profiles = data.get("Profiles")
    assert isinstance(profiles, list) and len(profiles) == 1, "Expected single profile in Profiles"
    prof = profiles[0]
    assert isinstance(prof, dict)

    guid = str(prof.get("Guid", ""))
    assert guid == ITERM_PROFILE_GUID, f"Expected Guid {ITERM_PROFILE_GUID}, got {guid}"
    assert RFC4122_UUID_RE.match(guid), f"Guid is not valid RFC 4122 hex UUID: {guid}"
    assert "Dynamic Profile Parent Name" not in prof, "Dynamic Profile Parent Name must be omitted"

    assert prof["Has Hotkey"] is True
    assert prof["HotKey Activated By Modifier"] is False
    valid_pairs = {(c.vk_code, c.ns_mod_flags) for c in CANDIDATE_CHORDS}
    pair = (prof["HotKey Key Code"], prof["HotKey Modifier Flags"])
    assert pair in valid_pairs, f"Unexpected HotKey (vk, flags) pair: {pair}"
    if expected_vk is not None:
        assert prof["HotKey Key Code"] == expected_vk

    assert prof["HotKey Window Animates"] is False
    assert prof["HotKey Window AutoHides"] is True
    assert prof["HotKey Window Floats"] is True
    assert prof["HotKey Window Reopens On Activation"] is False
    assert prof["Space"] == -1
    assert prof["Screen"] == -2
    assert prof["Window Type"] == 2


def main() -> None:
    parser = argparse.ArgumentParser(description="Automated verification & runtime test suite.")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Fail rather than skip if optional formal provers (z3 CLI / z3-solver) are missing.",
    )
    args = parser.parse_args()
    strict_mode = args.strict or (os.environ.get("CI", "").lower() in ("1", "true", "yes"))

    daemon = REPO_ROOT / "bin" / "terminal-o1-daemon"
    if not daemon.exists():
        run_checked(["make", "build"], "make build (compile bin/terminal-o1-daemon)")
    assert daemon.exists(), "bin/terminal-o1-daemon missing after build"

    # 1. Native Carbon daemon self-test, all 15 chords, & negative CLI validation
    run_checked([str(daemon), "--self-test"], "terminal-o1-daemon --self-test")
    help_proc = run_checked([str(daemon), "--help"], "terminal-o1-daemon --help")

    assert len(CANDIDATE_CHORDS) == 15, f"Expected 15 candidate chords, got {len(CANDIDATE_CHORDS)}"
    for chord in CANDIDATE_CHORDS:
        assert chord.ident in help_proc.stdout, f"--help missing chord identifier: {chord.ident}"
        chk = subprocess.run(
            [str(daemon), "--chord", chord.ident, "--self-test"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        assert chk.returncode == 0, f"--chord {chord.ident} failed (exit={chk.returncode}): {chk.stderr}"
    print("[PASS] All 15 CandidateChord identifiers verified in --help and CLI parser")

    negative_cases: list[tuple[list[str], str | None]] = [
        (["--chord", "nonexistent_chord"], "Unknown chord identifier"),
        (["--chord"], "Missing argument for --chord"),
        (["--vk", "invalid"], "Invalid --vk value"),
        (["--vk", "-1"], "Invalid --vk value"),
        (["--vk", "256"], "Invalid --vk value"),
        (["--vk"], "Missing argument for --vk"),
        (["--carbon-mods", "invalid"], "Invalid --carbon-mods value"),
        (["--carbon-mods", "4294967296"], "Invalid --carbon-mods value"),
        (["--backend", "app"], "requires --bundle-id"),
        (["--backend", "command"], "requires --exec"),
        (["--exec"], "Missing argument for --exec"),
        (["--wezterm-config", "/nonexistent/terminal-o1-missing-config.lua"], "does not exist"),
    ]
    for neg_args, expected_err in negative_cases:
        res = subprocess.run([str(daemon), *neg_args], cwd=REPO_ROOT, capture_output=True, text=True)
        assert res.returncode == 2, (
            f"Expected exit code 2 for args {neg_args}, got {res.returncode} (stderr={res.stderr!r})"
        )
        if expected_err is not None:
            assert expected_err in res.stderr, (
                f"Expected {expected_err!r} in stderr for {neg_args}, got {res.stderr!r}"
            )
    print(f"[PASS] {len(negative_cases)} negative CLI flag validation checks rejected cleanly (exit=2)")

    with tempfile.TemporaryDirectory() as install_tmp:
        tmp_prefix_bin = Path(install_tmp) / ".local" / "bin"
        tmp_xdg_cfg = Path(install_tmp) / ".config" / "terminal-o1"
        tmp_prefix_bin.mkdir(parents=True)
        tmp_xdg_cfg.mkdir(parents=True)
        shutil.copy2(daemon, tmp_prefix_bin / "terminal-o1-daemon")
        shutil.copy2(
            REPO_ROOT / "backends" / "wezterm" / "wezterm-quick.lua",
            tmp_xdg_cfg / "wezterm-quick.lua",
        )
        path_env = os.environ.copy()
        path_env["HOME"] = install_tmp
        path_env.pop("XDG_CONFIG_HOME", None)
        path_env["PATH"] = f"{tmp_prefix_bin}:{path_env.get('PATH', '')}"
        path_proc = subprocess.run(
            ["terminal-o1-daemon", "--self-test"],
            cwd=install_tmp,
            env=path_env,
            capture_output=True,
            text=True,
        )
        assert path_proc.returncode == 0, f"$PATH / XDG fallback --self-test failed: {path_proc.stderr}"
    print("[PASS] terminal-o1-daemon resolves _NSGetExecutablePath via $PATH & ~/.config/terminal-o1 fallback")

    # 2. Validate WezTerm Lua configuration hermetically with HOME=<tempdir>
    wez_cfg = REPO_ROOT / "backends" / "wezterm" / "wezterm-quick.lua"
    assert wez_cfg.exists(), "backends/wezterm/wezterm-quick.lua missing"
    wezterm_cli = discover_wezterm_cli()
    if wezterm_cli is not None:
        with tempfile.TemporaryDirectory() as tmp_home:
            hermetic_env = os.environ.copy()
            hermetic_env["HOME"] = tmp_home
            hermetic_env.pop("XDG_CONFIG_HOME", None)
            run_checked(
                [str(wezterm_cli), "--config-file", str(wez_cfg), "show-keys"],
                "WezTerm validates backends/wezterm/wezterm-quick.lua (hermetic HOME)",
                env=hermetic_env,
            )
    else:
        print("[SKIP] WezTerm CLI not installed on this runner; skipping live `wezterm show-keys` check")

    # 3. Validate LaunchAgent template, read-only probe, tie-breaking, & plistlib XML escaping
    plist_tpl = REPO_ROOT / "backends" / "wezterm" / "launchagent.plist.template"
    run_checked(["plutil", "-lint", str(plist_tpl)], "plutil -lint launchagent.plist.template")

    assert match_vscode_family_app("Cursor.app") is True
    assert match_vscode_family_app("Visual Studio Code.app") is True
    assert match_vscode_family_app("Cursorcerer.app") is False

    synthetic_tie_host = HostFacts(
        has_iterm2=False,
        has_wezterm=False,
        has_ghostty=False,
        has_vscode_family=False,
        vscode_apps=[],
        has_zed=False,
        has_sublime=False,
        has_xcode=False,
        has_daw=False,
        has_raycast_or_alfred=False,
        has_window_manager=False,
        has_keepassxc_or_1p=False,
        has_browsers=False,
        has_tmux=False,
        symbolic_ctrl_space_enabled=False,
        symbolic_ctrl_opt_space_enabled=False,
        symbolic_cmd_space_enabled=False,
        symbolic_cmd_grave_enabled=False,
        symbolic_source="synthetic",
    )
    ranked = rank_chords_for_host(synthetic_tie_host)
    assert ranked[0]["chord"].ident == "ctrl_semicolon", (  # type: ignore[attr-defined]
        f"Canonical tie-breaker failed: got {ranked[0]['chord'].ident}"  # type: ignore[attr-defined]
    )
    print("[PASS] Canonical CANDIDATE_CHORDS tie-breaking & VS Code/Cursor matcher verified")

    probe_proc = run_checked(
        [sys.executable, str(REPO_ROOT / "scripts" / "probe_host_and_generate.py")],
        "probe_host_and_generate.py runs read-only without mutating repo",
    )
    home_str = str(Path.home()).rstrip("/")
    if home_str and home_str != "/":
        assert home_str not in probe_proc.stdout, "probe_host_and_generate.py leaked raw $HOME in stdout"
    assert not (REPO_ROOT / "backends" / "wezterm" / "com.user.terminal-o1.wezterm.plist").exists(), (
        "Read-only probe must not write com.user.terminal-o1.wezterm.plist into repo"
    )

    with tempfile.TemporaryDirectory() as tmp_dir:
        special_root = Path(tmp_dir) / "R&D <Lab>"
        plist_out = special_root / "com.user.terminal-o1.wezterm.plist"
        iterm_out = special_root / "iterm2-quick-terminal.json"
        daemon_special = special_root / "bin" / "terminal-o1-daemon"
        cfg_special = special_root / "config" / "wezterm-quick.lua"
        log_special = special_root / "Logs" / "terminal-o1"

        run_checked(
            [
                sys.executable,
                str(REPO_ROOT / "scripts" / "probe_host_and_generate.py"),
                "--chord",
                "ctrl_quote",
                "--daemon-bin",
                str(daemon_special),
                "--wezterm-config",
                str(cfg_special),
                "--log-dir",
                str(log_special),
                "--write-wezterm-plist",
                str(plist_out),
                "--write-iterm-json",
                str(iterm_out),
            ],
            "probe_host_and_generate.py generates plist & iTerm2 JSON in `R&D <Lab>` tempdir",
        )
        run_checked(
            ["plutil", "-lint", str(plist_out)],
            "plutil -lint generated LaunchAgent plist with XML special characters (`R&D <Lab>`)",
        )
        parsed_plist = plistlib.loads(plist_out.read_bytes())
        assert parsed_plist["ProgramArguments"] == [
            str(daemon_special),
            "--backend",
            "wezterm",
            "--chord",
            "ctrl_quote",
            "--wezterm-config",
            str(cfg_special),
        ]
        assert parsed_plist["KeepAlive"] == {"SuccessfulExit": False}
        assert parsed_plist["ThrottleInterval"] == 10
        assert parsed_plist["StandardOutPath"] == str(log_special / "wezterm.out.log")
        assert parsed_plist["StandardErrorPath"] == str(log_special / "wezterm.err.log")
        assert not parsed_plist["StandardOutPath"].startswith("/tmp")
        assert not parsed_plist["StandardErrorPath"].startswith("/tmp")

        gen_iterm = json.loads(iterm_out.read_text(encoding="utf-8"))
        verify_iterm_profile_dict(gen_iterm, expected_vk=39)
    print("[PASS] Generated LaunchAgent plist & iTerm2 JSON round-trip invariants verified")

    # 4. Validate tracked iTerm2 Dynamic Profile JSON invariants
    iterm_json = REPO_ROOT / "backends" / "iterm2" / "iterm2-quick-terminal.json"
    tracked_iterm = json.loads(iterm_json.read_text(encoding="utf-8"))
    verify_iterm_profile_dict(tracked_iterm, expected_vk=41)
    print("[PASS] Tracked backends/iterm2/iterm2-quick-terminal.json invariants verified")

    # 5. Z3 SMT-LIB2 & Python Z3 verification (with clean preflight)
    z3_cli = shutil.which("z3")
    if z3_cli is not None:
        smt_res = run_checked([z3_cli, "formal/verify_o1.smt2"], "Z3 SMT-LIB2 formal proofs & witnesses")
        lines = [ln.strip() for ln in smt_res.stdout.splitlines() if ln.strip() in ("sat", "unsat")]
        assert lines == ["unsat", "unsat", "unsat", "sat", "sat"], f"Unexpected SMT-LIB2 results: {lines}"
    elif strict_mode:
        sys.stderr.write("[FAIL] `z3` CLI not found in PATH (required in --strict / CI mode)\n")
        sys.exit(1)
    else:
        print("[SKIP] `z3` CLI not found in PATH; skipping formal/verify_o1.smt2")

    if importlib.util.find_spec("z3") is not None:
        run_checked([sys.executable, "formal/verify_z3.py"], "Python Z3 multi-backend & collision optimizer")
    elif strict_mode:
        sys.stderr.write("[FAIL] Python `z3-solver` package not installed (required in --strict / CI mode)\n")
        sys.exit(1)
    else:
        print("[SKIP] Python `z3-solver` package not installed; skipping formal/verify_z3.py")

    # 6. Comment-aware zero `sorry` / custom `axiom` audit across Lean 4 files
    sample_stripped = strip_lean_comments_and_strings(
        '/- outer /- sorry -/ axiom -/ -- sorry\ndef msg := "sorry axiom"\ntheorem ok : True := trivial\n'
    )
    assert re.search(r"\bsorry\b", sample_stripped) is None
    assert re.search(r"\baxiom\b", sample_stripped) is None

    lean_files = [f for f in (REPO_ROOT / "formal").rglob("*.lean") if ".lake" not in f.parts]
    assert len(lean_files) >= 5, f"Expected >= 5 Lean source files, found {len(lean_files)}"
    for lf in sorted(lean_files):
        cleaned = strip_lean_comments_and_strings(lf.read_text(encoding="utf-8"))
        assert re.search(r"\bsorry\b", cleaned) is None, f"Found `sorry` token in {lf}"
        assert re.search(r"\baxiom\b", cleaned) is None, f"Found custom `axiom` declaration in {lf}"
    print(f"[PASS] Audited {len(lean_files)} Lean 4 source files (0 sorry, 0 custom axioms)")

    # 7. Verify `.gitignore` rules when inside a git checkout (safe in fresh clones & git archive!)
    if (REPO_ROOT / ".git").exists() and shutil.which("git") is not None:
        for ignored_rel in (
            "USER_TODOs.md",
            "bin/terminal-o1-daemon",
            "backends/wezterm/com.user.terminal-o1.wezterm.plist",
        ):
            chk_ignore = subprocess.run(
                ["git", "check-ignore", "-q", ignored_rel],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
            )
            assert chk_ignore.returncode == 0, f"{ignored_rel} must be ignored by .gitignore!"
        print("[PASS] .gitignore excludes USER_TODOs.md, bin/, and local LaunchAgent plist")
    else:
        print("[SKIP] Outside git worktree (e.g. git archive); skipping `git check-ignore` check")

    print("\nALL TESTS PASSED.")


if __name__ == "__main__":
    main()
