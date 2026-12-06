---
name: Feature Request
about: Propose a new terminal backend adapter, chord option, or formal property
title: "[Feature]: "
labels: ["enhancement"]
---

## Problem Statement

Describe the workflow or limitation you want to address.

## Proposed Solution

Describe the behavior, CLI flags, configuration option, or formal invariant you propose.

## Formal & Security Considerations

- Does this preserve zero macOS Accessibility TCC permissions and `SecureEventInput` compatibility?
- Does it affect the state machine (`o1_decide_hotkey_action` / `o1_decide_focus_change`) or candidate chord table (`formal/TerminalO1/` & `formal/verify_z3.py`)?

## Alternatives Considered

Any workarounds or alternative designs you evaluated.
