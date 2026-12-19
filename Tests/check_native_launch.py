#!/usr/bin/env python3
"""Source-level launch routing regression guard; runtime UI still needs a device."""
from pathlib import Path
src = Path("Sources/LCNativeGrid.m").read_text()
assert "openURL:url options" not in src, "Grid must not use the external URL launch path"
assert "NGInstallSwitcherCompatibility" not in src, "Do not replace LCSwitcher state"
assert "sendActionsForControlEvents:UIControlEventTouchUpInside" in src, "Use the actual native Run control"
assert "NGUniqueNativeIdentity" in src, "Require a unique native identity before launch"
assert "runButtonTapped" in src, "Require LiveContainer's genuine Run target"
assert 'NGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupID")' in src, "Read the Objective-C app group ID"
assert "initWithSuiteName:suite" in src, "Open LiveContainer's app-group defaults suite"
assert "appGroupUserDefault" not in src, "Do not call the Swift-only LCUtils.appGroupUserDefault accessor"
assert "LCOrignalBundleIdentifier" in src, "Honor doUseLCBundleId original bundle IDs"
assert "LCAppSortType" in src and "LCCustomSortOrder" in src, "Include LiveContainer sort settings"
assert "lastLaunched" in src, "Include lastLaunched in reload/sort state"
assert "container-folder-name" in src, "Copy launch URLs with the selected container"
assert "darkModeIcon" in src and "hasBorder:" in src, "Honor LiveContainer icon style and border"
assert "count > 1" in src, "Fast-fail ambiguous native banner matches"
assert "UITableViewStyleInsetGrouped" in src, "Present native inset-grouped Grid Settings"
assert "ellipsis.circle" in src, "Install a native Apps navigation menu button"
assert "previewForHighlightingContextMenuWithConfiguration" in src, "Use native context-menu icon previews"
assert "UIRefreshControl" in src, "Support pull-to-refresh"
print("Native launch source invariants passed")
