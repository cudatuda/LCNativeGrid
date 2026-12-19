# LCNativeGrid — 0.3.1 (experimental)

Host-only tweak for LiveContainer 3.8+. The Apps tab automatically displays a grid with app icons; no extra toolbar button, separate navigation screen, window or repeating timer.

## Installation

1. Download the `LCNativeGrid` artifact from a successful [GitHub Actions build](https://github.com/cudatuda/LCNativeGrid/actions). The artifact contains the raw `LCNativeGrid.dylib` file produced by CI.
2. Disable LCGridLayout and remove the previous LCNativeGrid.dylib (do not keep both versions). LCSwitcher may remain enabled.
3. Import `LCNativeGrid.dylib` into the root Tweaks folder and re-sign if prompted.
4. Enable **Load Tweaks to LiveContainer Itself** in developer settings (tap the version five times).
5. Fully restart LiveContainer and open Apps.

Tap an icon to launch. Long-press an icon or empty space for actions, grid settings or the native list. Search uses LiveContainer's existing Apps search field. In the native list, double-tap with two fingers to return to the grid. A full host restart restores grid mode.

## Implementation and limitations

- The existing SwiftUI app-list hosting controller, navigation bar and tab bar remain intact. A UIKit collection view covers the original scroll viewport without changing its alpha or touch state. This is a scoped view substitution, not a binary patch of SwiftUI's LazyVStack.
- Banner appearance/layout events discover the viewport; directory change events and app activation refresh the grid. Directory watchers are retried if an Applications folder did not exist yet. Disk scanning and icon loading run off the main thread. No polling and no window-level hooks.
- App launch invokes the existing, enabled native banner Run control instead of opening a URL. For off-screen apps the original scroll list is moved behind the grid until SwiftUI realizes the matching banner. A spinner blocks duplicate taps while seeking. Native container selection, authentication, signing, multitask settings and existing-window switching remain in LiveContainer's own path. No changes to app bundles/metadata. Copy launch URL remains a separate clipboard action and includes `container-folder-name` when a container is selected.
- Hidden apps are never listed in the grid, and ambiguous or unsupported entries require the native list. Apps that share a folder name across private and shared containers both remain visible. Apps without `LCAppInfo.plist` are listed with LiveContainer defaults. The stock list also provides full app settings, container selection and native context menus. Grid context menus provide Run, Copy launch URL, Native list and Grid settings, not all native actions.
- Search uses LiveContainer's `.searchable` field. Sort order follows LiveContainer's app-group defaults (`LCAppSortType`, `LCCustomSortOrder`, `lastLaunched`). When `doUseLCBundleId` is enabled, the original bundle ID from `LCAppInfo.plist` is used.
- Column count is computed from the current viewport width, including iPad and landscape. Labels follow Dynamic Type with truncation so large text does not clip.
- No LCSwitcher hooks. The native Run path avoids external URL dispatch, which caused the diagnostic host to restart instead of keeping multitask windows in the same process. Compatibility with LCSwitcher requires device testing. If a banner cannot be safely matched (for example duplicate app identities or a changed native layout), the stock list is opened instead. If no compatible scroll viewport is found or app metadata cannot be read, the stock list remains accessible.

## Build locally

On macOS with Xcode and the iPhoneOS SDK:

```bash
bash build.sh
```

Output: `dist/LCNativeGrid.dylib` (arm64, ad-hoc signed). GitHub Actions uploads that same raw `.dylib` as the `LCNativeGrid` artifact.

## Upstream

- https://github.com/LiveContainer/LiveContainer
- https://github.com/oilycn/LCSwitcher
