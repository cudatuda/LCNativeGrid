# LCNativeGrid — 0.2.2 diagnostic build

This branch is for debugging the LCSwitcher running/foreground highlight regression, not a release. It leaves the original switcher arguments unchanged and replaces the 0.2.1 status repair hooks with read-only observation. Grid view/launch behavior otherwise matches 0.2.1.

## Test

1. Replace the previous LCNativeGrid dylib with the diagnostic dylib. Keep LCSwitcher enabled and completely restart LiveContainer.
2. Launch two apps, open LCSwitcher's sidebar and observe highlighting.
3. Return to Apps, long-press an icon, choose **Next launch: native-only test**, and completely restart LiveContainer.
4. Launch the same two apps via the native list, then open the LCSwitcher sidebar.
5. In Files, open On My iPhone → LiveContainer and share `LCNativeGrid-diagnostics.txt`. Delete `LCNativeGrid-native-test.flag` and restart to re-enable the grid.

The native-only run does not install the banner hooks or mount a grid controller. The log contains session mode, OS/LC versions, lifecycle counts, selector availability, and counts of matching running apps/containers; no app names, bundle identifiers or UUID values are recorded. The log remains on-device.

Build with the diagnostic branch GitHub Actions workflow.
