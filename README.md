<p align="center"><img width="112" src="Artwork/CleanTray.svg" alt="Clean Tray"></p>

# Clean Tray

Clean Tray puts macOS menu bar items in a single row below the menu bar, clear of the camera housing. Choose status images and badges or use text labels without Screen Recording permission. Switch to the grid for labels.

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

In **System Settings → Privacy & Security**, allow **Clean Tray** under Accessibility to inspect and press status items. Screen Recording is optional. Turn on 显示托盘图标 in Clean Tray settings to use the actual images instead of text. Quit and reopen the app if macOS asks. See [Privacy](PRIVACY_POLICY.md).

## Controls

| Gesture | Result |
| --- | --- |
| Click the arrow or press Control + Option + Space | Toggle the panel. Press Escape to dismiss. |
| Click the gear or right-click the arrow | Choose compact or grid view, record a shortcut or arrange icons. |
| Drag an icon onto another icon | Change the shared panel order. Use 重置排序 to restore the native order. |
| Drag between rows in Settings | Move an item between 常驻 (pinned), 收纳 (drawer) and 完全隐藏 (excluded). 系统栏 follows the physical order of native items. |
| Option-click the arrow, then Command-drag an original icon across the divider | Use native menu bar placement. Refresh Settings after rearranging. |

Compact mode shows drawer items by default. Grid mode also includes pinned and native items. Clean Tray puts its pins immediately to the left of the arrow on left-to-right systems. Drag the highest-priority pin to the left. When space is limited, the remaining items stay accessible in the drawer.

The panel reuses the last images in memory and requests updated status snapshots when opened. Pins show a short label until the first snapshot. Badge values can be stale between openings. Use the refresh button in settings to request fresh images.

Use 整理菜单栏 to edit the native bar. Command-drag an item across the divider, then click the arrow to finish. Moving a native item into a managed row can attempt a Command-drag. Some native items are fixed. A covered icon may need manual placement.

Exclusion removes an item from the drawer and the normal collapsed bar. Its original can briefly appear during native expansion or when another menu opens. For a separate permanent section, enable the second divider under 通用设置, choose 整理菜单栏 and Command-drag the original past the second divider. Click the arrow when finished. This is a layout tool, not a privacy control.

## Verification

The main workflows were exercised on macOS 15.7.3 with a built-in display. Menu behavior varies by app. Multi-display placement and other macOS releases have not been fully tested. Run the standalone layout checks with the following commands.

```sh
swiftc hidden/Features/StatusBar/TrayLayout.swift Tests/LayoutTests.swift -o /tmp/clean-tray-layout-tests
/tmp/clean-tray-layout-tests
```
