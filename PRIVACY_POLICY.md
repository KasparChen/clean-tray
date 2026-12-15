# Clean Tray privacy

Clean Tray uses Accessibility to identify menu bar items and to open the menu you select. Moving a native item into the drawer in Settings may temporarily move the pointer to perform a Command-drag. The app checks the item under the pointer before dragging.

Screen Recording is optional. Without permission, Clean Tray uses text labels. With permission and 显示托盘图标 enabled, opening the drawer or settings requests individual status-window images via ScreenCaptureKit. Refreshing the settings list can also request images. There is no periodic screen capture. Images can include counts, text and other information displayed by those items. Clean Tray uses the images in memory for the panel, settings and pinned items. It does not record a desktop video, save these images to disk or upload them.

The app stores preferences, shortcut settings, item identifiers, exclusions, pinned items and ordering in local user defaults. You can revoke either permission in System Settings. This fork has no analytics service. Build dependencies are fetched from GitHub.

Report issues at [Clean Tray on GitHub](https://github.com/KasparChen/clean-tray). Check screenshots for private data before sharing them.
