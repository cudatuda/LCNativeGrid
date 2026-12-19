# LCNativeGrid — 0.4.0 (experimental)

Host-only tweak for LiveContainer 3.8+. The Apps tab automatically displays a native-feeling icon grid, with an Apps menu in LiveContainer's navigation bar and a Grid Settings sheet.

## Installation

1. Download the `LCNativeGrid` artifact from a successful [GitHub Actions build](https://github.com/cudatuda/LCNativeGrid/actions). The artifact contains the raw `LCNativeGrid.dylib` file produced by CI.
2. Disable LCGridLayout and remove the previous LCNativeGrid.dylib (do not keep both versions). LCSwitcher may remain enabled.
3. Import `LCNativeGrid.dylib` into the root Tweaks folder and re-sign if prompted.
4. Enable **Load Tweaks to LiveContainer Itself** in developer settings (tap the version five times).
5. Fully restart LiveContainer and open Apps.

Tap an icon to launch. Long-press an icon for the native context menu (Launch, App Settings, Container, Native List, Grid Settings). Use the ellipsis menu in the Apps navigation bar to switch Grid/List, change sort or grouping, or open Grid Settings. Search uses the grid's own search bar under the navigation bar. Pull down to refresh. In the native list, double-tap with two fingers to return to the grid.

## Implementation and limitations

- The existing SwiftUI app-list hosting controller, navigation bar and tab bar remain intact. A UIKit collection view covers the original scroll viewport without changing its alpha or touch state. An `ellipsis.circle` menu button is appended to the existing Apps bar items and does not replace LiveContainer's `+`, link, or sort controls.
- Banner appearance/layout events discover the viewport; directory change events, pull-to-refresh, and app activation refresh the grid. Directory watchers are retried if an Applications folder did not exist yet. Disk scanning and cached icon file reads run off the main thread. LiveContainer icon generation, collection-view updates, navigation-bar changes, and other UIKit/Auto Layout work stay on the main thread.
- App launch invokes the existing, enabled native banner Run control instead of opening a URL. App Settings seeks the same native banner and opens LiveContainer's settings path when that selector is available. A spinner blocks duplicate taps while seeking. Native container selection, authentication, signing, multitask settings and existing-window switching remain in LiveContainer's own path. Copy launch URL includes `container-folder-name` when a container is selected.
- Hidden apps are never listed in the grid. Apps that share a folder name across private and shared containers both remain visible. Apps without `LCAppInfo.plist` are listed with LiveContainer defaults. Ambiguous identities still require the native list.
- The grid has its own minimal search bar that scrolls with the icons and filters live. LiveContainer's native Apps search stays available in list mode and is hidden while the grid is showing. Sort can sync with LiveContainer's app-group defaults (`LCAppSortType`, `LCCustomSortOrder`, `lastLaunched`) or use a grid override. When `doUseLCBundleId` is enabled, the original bundle ID from `LCAppInfo.plist` is used.
- The grid uses the navigation-bar safe area for its top inset so the search bar and first row start just below the bar, and the scrollbar reaches that same top edge. The last row still clears the tab bar. The Apps menu button is merged with LiveContainer's existing `link` and `sort` buttons and re-injected if SwiftUI rebuilds the navigation bar.
- Grid Settings is an inset-grouped sheet persisted in `NSUserDefaults`: portrait columns default to 4 (Auto on iPhone portrait also uses 4), landscape/iPad columns stay responsive, plus icon size, spacing, labels, badges, grouping, sort, default view, and haptics. Picker rows open a native `UIMenu` on the tapped row.
- No LCSwitcher hooks. If a banner cannot be safely matched, the stock list is opened instead. If no compatible scroll viewport is found or app metadata cannot be read, the stock list remains accessible.

## Build locally

On macOS with Xcode and the iPhoneOS SDK:

```bash
bash build.sh
```

Output: `dist/LCNativeGrid.dylib` (arm64, ad-hoc signed). GitHub Actions uploads that same raw `.dylib` as the `LCNativeGrid` artifact.

## Upstream

- https://github.com/LiveContainer/LiveContainer
- https://github.com/oilycn/LCSwitcher
