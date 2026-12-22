<p align="center">
  <img width="104" src="assets/logo.svg" alt="Clean Tray">
</p>

<h1 align="center">Clean Tray</h1>

<p align="center">
  A macOS menu bar drawer that puts extra status icons below the bar, clear of the notch.
</p>

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img width="760" src="assets/screenshots/settings-grid-en.png" alt="Clean Tray Settings - App Grid">
</p>

## What it does

- **Stays clear of the notch**: Extra icons open in a floating drawer under the arrow instead of expanding across the top bar.
- **Two layouts**: Switch between **Compact Bar** (single horizontal strip) and **App Grid** (5-column matrix) with a 1:1 preview in Settings.
- **Live icons**: Renders real status windows via ScreenCaptureKit, including live percentages, unread counts, and badges.
- **Separate System Bar**: Native macOS items right of the divider (Clock, Wi-Fi, Control Center, Battery) stay read-only on the top bar and never enter the drawer.
- **Four-zone drag layout**: Drag icons between **Pinned**, **Drawer**, and **Hidden** (or right-click to move). Pins that no longer fit on the bar overflow into the drawer automatically.
- **Local and quiet**: Images stay in memory only, with no disk writes, network calls, or telemetry. Built-in English and Simplified Chinese UI switch immediately without restart.

## Screenshots

| Compact Bar | App Grid (5 columns) |
| :---: | :---: |
| <img src="assets/screenshots/drawer-compact.png" alt="Compact Bar drawer"> | <img src="assets/screenshots/drawer-grid.png" alt="App Grid drawer"> |

| Settings (Compact Bar) | Panel & Behavior |
| :---: | :---: |
| <img src="assets/screenshots/settings-compact-en.png" alt="Compact Bar settings"> | <img src="assets/screenshots/settings-panel-en.png" alt="Panel and Behavior settings"> |

## Build and install

Clean Tray is source-only with no notarized binary release. You need a local **Apple Development** certificate in Keychain so macOS keeps Accessibility and Screen Recording grants across rebuilds (ad-hoc `-` signing is rejected).

```sh
git clone https://github.com/KasparChen/clean-tray.git
cd clean-tray
./scripts/build-local.sh
```

Copy `DerivedData/Build/Products/Release/Clean Tray.app` into `/Applications`.

- Multiple certificates in Keychain: pass `SIGNING_IDENTITY="<SHA-1 or name>"` (and optionally `DEVELOPMENT_TEAM`).
- Before upgrading an existing install, verify signing compatibility:

```sh
bash Tests/SigningTests.sh "/Applications/Clean Tray.app" "DerivedData/Build/Products/Release/Clean Tray.app"
```

## Setup and usage

### 1. Permissions

Quit other menu bar managers first so dividers do not conflict. Clean Tray needs two permissions:

- **Accessibility**: Opens the native menu when you click a collapsed icon.
- **Screen Recording**: Captures live status-bar icon images.

Normal startup checks permissions passively without opening System Settings. For a guided setup window, quit Clean Tray and run:

```sh
open "/Applications/Clean Tray.app" --args --request-screen-recording
```

### 2. Four zones

| Zone | Behavior |
| --- | --- |
| **System Bar** | Native items right of the divider. Read-only, never enters the drawer. |
| **Pinned** | Kept left of the arrow. Overflows into the drawer when top-bar space runs out. |
| **Drawer** | Shown in the floating panel (Compact Bar or 5-column App Grid). |
| **Hidden** | Removed from both the collapsed bar and the drawer. |

### 3. Controls

| Action | Result |
| --- | --- |
| Click the arrow or press `⌃⌥Space` | Toggle the drawer (`Esc` closes; shortcut editable in Settings). |
| Right-click the arrow or click the gear | Open Settings (or double-click the app in Finder). |
| Drag or right-click an icon in Settings | Reorder or move across **Pinned**, **Drawer**, and **Hidden**. |
| `⌥`-click the arrow (or **Arrange Bar**) | Temporarily expand the native bar to `⌘`-drag icons across the divider. |
| **Reset Order** | Restore default icon order. |

Optional toggles under **Panel & Behavior**:
- **Show pinned items in drawer**: List visible pinned icons inside the drawer too (off by default; only drawer items and overflowed pins appear).
- **Enable always-hidden section**: Adds a second divider for rarely used icons (`Arrange Bar`, then `⌘`-drag left of it). This is a layout tool, not a privacy control.

## Compatibility

- **Requires**: macOS 14.0+ (Sonoma or later), Xcode, Swift Package Manager.
- **Tested on**: macOS 15 (Sequoia).
- **Untested**: macOS 26/27 have not been tested and may restrict legacy menu-bar hiding depending on Apple system policies.

## FAQ and developer notes

<details>
<summary><strong>Permissions look enabled, but icons fail to load after rebuilding</strong></summary>

macOS binds ad-hoc grants to a single binary hash, so an old entry can appear enabled while failing on a new build. Quit Clean Tray, delete old entries in **System Settings -> Privacy & Security -> Accessibility** and **Screen & System Audio Recording**, add `/Applications/Clean Tray.app`, and open it from Finder. See [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

</details>

<details>
<summary><strong>Why can't I drag Clock or Wi-Fi into the drawer?</strong></summary>

Items right of the divider belong to macOS and stay read-only in **System Bar**. To move a third-party app across the divider, click **Arrange Bar** (or `⌥`-click the arrow) and `⌘`-drag it on the top menu bar.

</details>

<details>
<summary><strong>How often does icon capture run?</strong></summary>

Icons warm once at launch and stay cached in memory. Managed icons refresh roughly every 5 seconds while the drawer is open and roughly every 15 seconds for visible pins while closed. When the drawer is closed with no visible pins, no background capture runs. System Bar icons are only captured while Settings is open.

</details>

<details>
<summary><strong>Run standalone unit tests</strong></summary>

```sh
swiftc -parse-as-library Sources/CleanTray/Features/StatusBar/TrayLayout.swift Tests/LayoutTests.swift -o /tmp/clean-tray-layout-tests && /tmp/clean-tray-layout-tests
swiftc -parse-as-library -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit Sources/CleanTray/Common/Constant.swift Sources/CleanTray/Features/StatusBar/Tray{Layout,Items}.swift Tests/CaptureTests.swift -o /tmp/clean-tray-capture-tests && /tmp/clean-tray-capture-tests
```

</details>

## Privacy and license

- **Privacy**: Captured images stay in memory only. No disk writes, no network traffic, no telemetry. See [PRIVACY_POLICY.md](PRIVACY_POLICY.md).
- **License**: [MIT](LICENSE). Independent fork of [Hidden Bar](https://github.com/consolelabs/hidden) from [`a971149`](https://github.com/consolelabs/hidden/commit/a971149e7a662c5a37e3ef7b8c9864c52bb2cc20) (original Dwarves Foundation copyright kept in [LICENSE](LICENSE)).
- **Contributing**: See [CONTRIBUTING.md](CONTRIBUTING.md).
