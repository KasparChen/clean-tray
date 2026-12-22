# Clean Tray Privacy Policy

Explicit permission setup runs separately from normal startup. It requests Screen Recording once if needed, and Accessibility is requested only when you click its button. Setup does not capture images or open System Settings automatically.

Clean Tray uses Accessibility to identify menu bar items and to open the native menu of an item you select. Moving a native item into a managed section in Settings may temporarily move the pointer to perform a Command-drag; Clean Tray verifies the item under the pointer before dragging.

With **Show tray icons** enabled and both permissions granted, Clean Tray requests individual status-window images through ScreenCaptureKit. It prepares the initial view once at launch. Opening the drawer panel, viewing or refreshing Settings, or finishing a native rearrangement can update the images. While editing in Settings, Clean Tray checks status-window sizes and membership roughly every three seconds and refreshes new or resized items. While the drawer panel is open, it refreshes roughly every five seconds. When closed, only visible managed pins are refreshed, roughly every fifteen seconds. With no visible pins and the panel closed, no periodic capture runs. Native System Bar icons are only captured while Settings is open. ScreenCaptureKit calls run sequentially and a reported access denial stops capture for the session. Turning off **Show tray icons** cancels pending updates and clears the in-memory image cache.

Status images may contain counts, text, or other information displayed by those menu bar items. Clean Tray keeps them in memory only for rendering the drawer panel, Settings, and pinned items. It does not record desktop video, write captured images to disk, or transmit them over the network.

Preferences, shortcut bindings, item identifiers, exclusions, pinned items, and ordering are stored locally in `UserDefaults`. You can revoke either permission at any time in macOS System Settings. This project contains no analytics or telemetry services. Build dependencies are fetched from GitHub via Swift Package Manager.

Report issues at [Clean Tray on GitHub](https://github.com/KasparChen/clean-tray/issues). Check screenshots for private data before sharing them.
