<p align="center"><img width="112" src="Artwork/CleanTray.svg" alt="Clean Tray"></p>

# Clean Tray

Clean Tray organizes macOS menu bar items into a floating drawer right below the menu bar, clear of the camera housing. Both the **Compact Bar** (single strip) and **App Grid** (5-column matrix) render live status windows—including dynamic counts and badges—and stay strictly separate from native macOS System Bar items (Clock, Control Center, Wi-Fi, Battery).

This is an independent [Hidden Bar](https://github.com/consolelabs/hidden) fork based on [a971149](https://github.com/consolelabs/hidden/commit/a971149e7a662c5a37e3ef7b8c9864c52bb2cc20). The UI supports both **English** and **Simplified Chinese** (follows macOS system language or switches instantly in Settings). The original MIT license and copyright notice are in [LICENSE](LICENSE).

## Compatibility

- **Deployment target**: macOS 14.0+ (Sonoma or later), built with Xcode and Swift Package Manager.
- **Tested on**: macOS 15 (Sequoia).
- **Note on newer macOS releases**: macOS 26/27 have not been tested and may restrict legacy menu-bar hiding mechanisms depending on Apple system policies.

## Build and run

Clean Tray is distributed as source for local signing and has no notarized binary release. A valid local **Apple Development** signing identity in your macOS Keychain is required so macOS keeps Accessibility and Screen Recording grants across rebuilds:

```sh
./scripts/build-local.sh
```

The script resolves the pinned `HotKey` package dependency, builds the Release bundle in `DerivedData/Build/Products/Release`, and verifies a stable designated code-signing requirement (ad-hoc `-` signing is intentionally rejected). If you have multiple signing identities, pass `SIGNING_IDENTITY` (SHA-1 hash or certificate name) and optionally `DEVELOPMENT_TEAM`.

Before upgrading an existing installation, verify that the new build satisfies the installed app's signing requirement:

```sh
bash Tests/SigningTests.sh "/Applications/Clean Tray.app" "DerivedData/Build/Products/Release/Clean Tray.app"
```

### Permissions & setup

Install `Clean Tray.app` in `/Applications` and quit other menu bar managers first. Double-click the running app in Finder (or right-click the menu bar arrow) to reopen Settings.

Clean Tray requires two macOS permissions:
- **Accessibility** — to trigger native menus for collapsed status items.
- **Screen Recording** — to capture live status-bar icon images.

Normal launches check access passively without opening System Settings. For an explicit setup flow, quit Clean Tray and run:

```sh
open "/Applications/Clean Tray.app" --args --request-screen-recording
```

The **Show tray icons** toggle in **Panel & Behavior** reflects your preference. When permissions are unavailable, original icons remain visible on the native menu bar.

macOS binds ad-hoc signing requirements to individual binaries, so an earlier grant can appear enabled while failing silently on a new build. If migrating from an ad-hoc build, quit Clean Tray, remove old entries under **System Settings → Privacy & Security → Accessibility** and **Screen & System Audio Recording**, add `/Applications/Clean Tray.app`, and launch from Finder. See [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) and [PRIVACY_POLICY.md](PRIVACY_POLICY.md).

## Controls & Settings

Settings is organized into three sections: **Menu Bar**, **General & System**, and **Panel & Behavior**.

In **Menu Bar**, icons are arranged across four zones from top to bottom:
1. **System Bar** — Read-only preview of native items to the right of the divider (never mixed into Compact Bar or App Grid).
2. **Pinned** — Managed icons mirrored immediately to the left of the arrow; any pins that exceed available bar width automatically overflow into the drawer.
3. **Drawer** — Primary WYSIWYG canvas with an inline **Compact Bar / App Grid** switcher. Grid positions map 1:1 to the 5-column floating drawer.
4. **Hidden** — Excluded from both the menu bar and the drawer.

| Gesture | Result |
| --- | --- |
| Click the arrow or press your global shortcut | Toggle the floating drawer panel. Press `Esc` to dismiss. |
| Click the gear or right-click the arrow | Open Settings. |
| Drag an icon within or across zones in Settings | Reorder with left/right insertion indicator or move between **Pinned**, **Drawer**, and **Hidden**. Right-click an icon for one-click zone moves. |
| Click **Reset Order** in Settings | Restore default icon ordering. |
| Option-click the arrow (or click **Arrange Bar**) | Temporarily expand the native menu bar to `⌘`-drag icons across the divider. |

By default, both **Compact Bar** and **App Grid** show only **Drawer** items plus any overflowed **Pinned** items. Enable **Show pinned items in drawer** under **Panel & Behavior** to also list managed pinned icons in either layout.

Clean Tray warms the initial view once and reuses status images in memory. Opening the drawer refreshes managed icons on demand (roughly every 5 seconds while open; visible managed pins refresh roughly every 15 seconds while closed; no background capture runs when the drawer is closed and no pins are visible). Native System Bar icons are only captured while Settings is open.

Exclusion removes an item from the drawer and collapsed bar, though its original may briefly appear during native expansion. For a separate permanent section, enable **Enable always-hidden section** under **Panel & Behavior**, click **Arrange Bar**, and `⌘`-drag items past the second divider. This is a layout tool, not a privacy control.

## Verification

Run the standalone unit tests on macOS:

```sh
swiftc -parse-as-library hidden/Features/StatusBar/TrayLayout.swift Tests/LayoutTests.swift -o /tmp/clean-tray-layout-tests
/tmp/clean-tray-layout-tests
swiftc -parse-as-library -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit hidden/Common/Constant.swift hidden/Features/StatusBar/Tray{Layout,Items}.swift Tests/CaptureTests.swift -o /tmp/clean-tray-capture-tests
/tmp/clean-tray-capture-tests
```
