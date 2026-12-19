# LCNativeGrid — 0.2.1 (experimental)

Host-only tweak for LiveContainer 3.8+. The Apps tab automatically displays a grid with app icons; no extra toolbar button, separate navigation screen, window or repeating timer.

## Installation

1. Download the LCNativeGrid ZIP artifact from a successful [GitHub Actions build](https://github.com/cudatuda/LCNativeGrid/actions).
2. Disable LCGridLayout and remove the previous LCNativeGrid.dylib (do not keep both versions). LCSwitcher may remain enabled.
3. Import LCNativeGrid.dylib into the root Tweaks folder and re-sign if prompted.
4. Enable **Load Tweaks to LiveContainer Itself** in developer settings (tap the version five times).
5. Fully restart LiveContainer and open Apps.

Tap an icon to launch. Long-press an icon for actions, grid settings (4 or 5 columns) or the native list. In the native list, double-tap with two fingers to return to the grid. A full host restart restores grid mode.

## Implementation and limitations

- The existing SwiftUI app-list hosting controller, navigation bar and tab bar remain intact. A UIKit collection view covers the original scroll viewport without changing its alpha or touch state. This is a scoped view substitution, not a binary patch of SwiftUI's LazyVStack.
- Banner appearance/layout events discover the viewport; directory change events and app activation refresh the grid. No polling and no window-level hooks.
- App launch and authentication use LiveContainer's normal URL route. No changes to app bundles/metadata.
- Hidden apps are never listed in the grid, and ambiguous or unsupported entries require the native list. The stock list also provides full app settings, container selection and native context menus. Grid context menus provide Run, Copy launch URL, Native list and Grid settings, not all native actions.
- Search, alphabetical/reverse alphabetical, date and custom-order modes are supported when the corresponding metadata is readable; default ordering is alphabetical.
- LCSwitcher compatibility: when its known drawer selectors exist, the tweak supplements running/foreground display state from LiveContainer's native multitask registry and visible decorated windows, including alternate data containers. This is display-only, leaves LCSwitcher's action routing unchanged and requires device testing. If no native multitask state is available, the original drawer behaves unchanged. If no compatible scroll viewport is found or app metadata cannot be read, the stock list remains accessible.

## Build locally

On macOS with Xcode and the iPhoneOS SDK:

```bash
bash build.sh
```

Output: `dist/LCNativeGrid.dylib` (arm64, ad-hoc signed).

## Upstream

- https://github.com/LiveContainer/LiveContainer
- https://github.com/oilycn/LCSwitcher
