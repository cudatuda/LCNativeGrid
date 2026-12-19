#!/usr/bin/env python3
"""Source-level launch routing regression guard; runtime UI still needs a device."""
from pathlib import Path
src = Path("Sources/LCNativeGrid.m").read_text()
assert "openURL:url options" not in src, "Grid must not use the external URL launch path"
assert "NGInstallSwitcherCompatibility" not in src, "Do not replace LCSwitcher state"
assert "sendActionsForControlEvents:UIControlEventTouchUpInside" in src, "Use the actual native Run control"
assert "NGUniqueNativeIdentity" in src, "Require a unique native identity before launch"
assert "runButtonTapped" in src, "Require LiveContainer's genuine Run target"
print("Native launch source invariants passed")
