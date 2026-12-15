<p align="center"><img width="112" src="Artwork/CleanTray.svg" alt="Clean Tray"></p>

# Clean Tray

Clean Tray puts macOS menu bar items in a single row below the menu bar, clear of the camera housing. Open the row to see the icons and badges that the apps draw in the menu bar. Switch to the grid for labels.

This is an independent [Hidden Bar](https://github.com/consolelabs/hidden) fork based on [a971149](https://github.com/consolelabs/hidden/commit/a971149e7a662c5a37e3ef7b8c9864c52bb2cc20). The interface is primarily in Simplified Chinese. The original MIT license and copyright notice are in [LICENSE](LICENSE).

## Build and run

This is a source release for **macOS 14 or later**. The local build is ad hoc signed and has not been notarized. It uses Xcode and Swift Package Manager to fetch the pinned HotKey dependency.

```sh
git clone https://github.com/KasparChen/clean-tray.git
cd clean-tray
xcodebuild -scheme 'Clean Tray' -configuration Release -derivedDataPath ./DerivedData build
open 'DerivedData/Build/Products/Release/Clean Tray.app'
```

Quit Hidden Bar and other menu bar managers before launching. Keep the build at a stable path. Rebuilding or moving it can require fresh permissions.

In **System Settings → Privacy & Security**, allow **Clean Tray** under Accessibility and Screen Recording. Quit and reopen the app if macOS asks. Accessibility lets Clean Tray inspect and press status items. ScreenCaptureKit reads the individual status windows to display their icons, badges and text. See [Privacy](PRIVACY_POLICY.md).

## Controls

| Gesture | Result |
| --- | --- |
| Click the arrow or press Control + Option + Space | Toggle the panel. Press Escape to dismiss. |
| Right-click the arrow → 偏好设置 | Choose compact or grid view, record a shortcut or arrange icons. |
| Drag an icon onto another icon | Change the shared panel order. Use 重置排序 to restore the native order. |
| Drag between rows in Settings | Move an item between 常驻 (pinned), 收纳 (drawer) and 完全隐藏 (excluded). |
| Option-click the arrow, then Command-drag an original icon across the divider | Use native menu bar placement. Refresh Settings after rearranging. |

Compact mode shows drawer items by default. Grid mode includes pinned items. The panel samples icons when opened. Pinning an item behind the divider adds a clickable copy of its status image, refreshed about every five seconds. Moving a native item into the drawer attempts a Command-drag. Some system items are fixed, and a covered icon may need manual placement.

Exclusion removes an item from both panels and the normal collapsed bar. Its original can briefly appear during native expansion or when another menu opens. For a separate permanent section, enable the second divider under 通用设置, Command-drag the originals beyond it and hide the dividers. This is a layout tool, not a privacy control.

## Verification

The main workflows were exercised on macOS 15.7.3 with a built-in display. Menu behavior varies by app. Multi-display placement and other macOS releases have not been fully tested. Run the standalone layout checks with the following commands.

```sh
swiftc hidden/Features/StatusBar/TrayLayout.swift Tests/LayoutTests.swift -o /tmp/clean-tray-layout-tests
/tmp/clean-tray-layout-tests
```
