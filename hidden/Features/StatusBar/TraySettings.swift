import SwiftUI
import HotKey
import ApplicationServices

// Only invoked by a user's click. The asynchronous prompt returning false
// does not mean the user declined, and must never disable the next click.
@MainActor enum TrayAccessibility {
    static func request() -> Bool {
        guard TrayItems.sessionActive else { return false }
        if AXIsProcessTrusted() { return true }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    static func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}

private enum TrayTheme {
    // Light porcelain palette aligned with the Clean Tray app icon.
    static let canvas = Color(red: 0.969, green: 0.969, blue: 0.961)           // #F7F7F5
    static let canvasNS = NSColor(srgbRed: 0.969, green: 0.969, blue: 0.961, alpha: 1)
    static let sidebar = Color(red: 0.937, green: 0.937, blue: 0.929)          // #EFEFED
    static let surface = Color.white
    static let surfaceSubtle = Color(red: 0.949, green: 0.949, blue: 0.937)    // #F2F2EF
    static let border = Color(red: 0.890, green: 0.898, blue: 0.906)           // #E3E5E7
    static let borderStrong = Color(red: 0.851, green: 0.863, blue: 0.871)     // #D9DCDE
    static let borderSubtle = Color(red: 0.925, green: 0.933, blue: 0.922)     // #ECEEEB
    static let ink = Color(red: 0.090, green: 0.102, blue: 0.114)              // #171A1D
    static let inkSecondary = Color(red: 0.322, green: 0.349, blue: 0.376)     // #525960
    static let inkMuted = Color(red: 0.408, green: 0.439, blue: 0.471)         // #687078
    static let crimson = Color(red: 0.714, green: 0.247, blue: 0.275)          // #B63F46
    static let crimsonDeep = Color(red: 0.612, green: 0.196, blue: 0.224)      // #9C3239
    static let crimsonSoft = Color(red: 0.714, green: 0.247, blue: 0.275).opacity(0.09)
    static let crimsonBorder = Color(red: 0.714, green: 0.247, blue: 0.275).opacity(0.34)
    static let statusOK = Color(red: 0.176, green: 0.416, blue: 0.310)         // #2D6A4F
    static let statusOKSoft = Color(red: 0.176, green: 0.416, blue: 0.310).opacity(0.10)
    static let statusOKBorder = Color(red: 0.176, green: 0.416, blue: 0.310).opacity(0.25)

    // Optical preview wells (adaptive to catalog.bright)
    static let darkWell = Color(red: 0.106, green: 0.122, blue: 0.137)         // #1B1F23
    static let darkWellReadonly = Color(red: 0.137, green: 0.157, blue: 0.176) // #23282D
    static let darkWellDrop = Color(red: 0.137, green: 0.114, blue: 0.125)     // #231D20
    static let darkWellBorder = Color(red: 0.169, green: 0.192, blue: 0.216)   // #2B3137
    static let darkWellReadonlyBorder = Color(red: 0.188, green: 0.216, blue: 0.243)
    static let darkWellTile = Color.white.opacity(0.05)
    static let darkWellTileBorder = Color.white.opacity(0.09)
    static let darkWellEmptySlot = Color.white.opacity(0.08)
    static let lightWell = Color(red: 0.945, green: 0.949, blue: 0.937)        // #F1F2EF
    static let lightWellReadonly = Color(red: 0.925, green: 0.933, blue: 0.922) // #ECEEEB
    static let lightWellDrop = Color(red: 0.965, green: 0.925, blue: 0.925)    // #F6ECEC
    static let lightWellBorder = Color(red: 0.867, green: 0.875, blue: 0.882)  // #DDDFE1
    static let lightWellTile = Color.white.opacity(0.86)
    static let lightWellTileBorder = Color(red: 0.090, green: 0.102, blue: 0.114).opacity(0.09)
    static let lightWellEmptySlot = Color(red: 0.090, green: 0.102, blue: 0.114).opacity(0.09)
    static let laneNeutralAccent = Color(red: 0.604, green: 0.635, blue: 0.667) // #9AA2AA
    static let laneSystemAccent = Color(red: 0.769, green: 0.788, blue: 0.808)  // #C4C9CE
}

private struct WindowDragHandle: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> DragView { DragView(frame: .zero) }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

@MainActor
private final class MenuActionProxy: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke(_ sender: Any?) { handler() }
}

@MainActor
final class TraySettings: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = TraySettings()
    private var window: NSWindow?
    private var observedWidths = [CGWindowID: CGFloat]()
    private var changeTimer: Timer?
    private var languageObserver: NSObjectProtocol?
    var isEditing: Bool { window?.isVisible == true && window?.isMiniaturized == false }

    // Inspect only window geometry while editing. Do not replace drag targets under the pointer.
    @objc func refreshIfChanged() {
        guard isEditing, !busy, NSEvent.pressedMouseButtons == 0, TrayItems.sessionActive,
              TrayCatalog.shared.issue == nil, !TrayCatalog.shared.isLoading, let frames = controller.geometry else { return }
        let widths = TrayItems.windowWidths()
        guard widths != observedWidths else { return }
        observedWidths = widths
        TrayCatalog.shared.refresh(frames, scope: .settings, force: true, automatic: true)
    }

    func windowWillClose(_ notification: Notification) {
        changeTimer?.invalidate()
        changeTimer = nil
    }

    @Published var message: String?
    @Published var messageIsWarning = false
    @Published var busy = false
    private var controller: StatusBarController {
        (NSApp.delegate as! AppDelegate).statusBarController
    }

    func open() {
        if window == nil {
            let view = NSHostingController(rootView: SettingsView(model: self))
            let panel = NSWindow(contentViewController: view)
            panel.title = L10n.tr("settings.window.title", fallback: "Clean Tray Settings")
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.styleMask = [.closable, .titled, .miniaturizable, .fullSizeContentView]
            panel.isMovableByWindowBackground = false
            panel.backgroundColor = TrayTheme.canvasNS
            panel.appearance = NSAppearance(named: .aqua)
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            window = panel

            languageObserver = NotificationCenter.default.addObserver(
                forName: L10n.languageChangedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.window?.title = L10n.tr("settings.window.title", fallback: "Clean Tray Settings")
                    self?.message = nil
                    self?.messageIsWarning = false
                }
            }
        }
        if window?.isVisible == false { window?.center() }
        window?.bringToFront()
        observedWidths = TrayItems.windowWidths()
        changeTimer?.invalidate()
        changeTimer = Timer.scheduledTimer(timeInterval: 3, target: self,
            selector: #selector(refreshIfChanged), userInfo: nil, repeats: true)
        changeTimer?.tolerance = 0.6
        message = nil
        messageIsWarning = false
        refresh()
    }

    func refresh() {
        guard !busy, window?.isVisible == true else { return }
        guard let geometry = controller.geometry else { return }
        TrayCatalog.shared.refresh(geometry, scope: .settings)
    }

    func enableImages(_ enabled: Bool) {
        TrayLayout.shared.useImages = enabled
        TrayCatalog.shared.checkAccess()
        if enabled { refresh() }
    }

    func arrangeNative() {
        window?.close()
        controller.beginArranging()
    }

    private func zoneDisplayName(_ placement: Placement) -> String {
        switch placement {
        case .pinned: return L10n.tr("settings.lane.pinned")
        case .drawer: return L10n.tr("settings.lane.drawer")
        case .excluded: return L10n.tr("settings.lane.excluded")
        }
    }

    func drop(_ source: TrayItem, in placement: Placement, on target: TrayItem?, after: Bool = true, among entries: [TrayItem]) {
        guard !busy else { return }
        let layout = TrayLayout.shared
        let ids = entries.map(\.id)
        message = nil
        messageIsWarning = false
        if source.permanent {
            message = L10n.tr("settings.msg.permanent")
            messageIsWarning = true
            return
        }
        if ids.contains(source.id) {
            if let target = target {
                layout.move(source.id, to: target.id, after: after, visible: ids)
            } else if let last = ids.last {
                layout.move(source.id, to: last, after: true, visible: ids)
            }
            message = L10n.format("settings.msg.reordered", source.caption, zoneDisplayName(placement))
            messageIsWarning = false
            return
        }
        // Preserve the exact drop target when moving between rows.
        busy = true
        Task {
            var success = true
            if !source.hidden {
                try? await Task.sleep(nanoseconds: 100_000_000)
                success = await controller.relocate(source, pinned: false)
            }
            if success {
                layout.setExcluded(source.id, placement == .excluded)
                layout.setMirrored(source.id, placement == .pinned)
                if let target = target {
                    layout.move(source.id, to: target.id, after: after, visible: ids + [source.id])
                } else if let last = ids.last {
                    layout.move(source.id, to: last, after: true, visible: ids + [source.id])
                }
                controller.syncPins()
                message = L10n.format("settings.msg.moved", source.caption, zoneDisplayName(placement))
                messageIsWarning = false
            } else {
                message = L10n.format("settings.msg.relocate_failed", source.caption)
                messageIsWarning = true
            }
            if !source.hidden || placement == .pinned {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            busy = false
            if !source.hidden, let frames = controller.geometry {
                TrayCatalog.shared.refresh(frames, scope: window?.isVisible == true ? .settings : .metadata, force: true)
            }
        }
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case menuBar
    case general
    case panel

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .menuBar: return "menubar.rectangle"
        case .panel: return "slider.horizontal.3"
        case .general: return "gearshape"
        }
    }

    var navKey: String {
        switch self {
        case .menuBar: return "settings.nav.menubar"
        case .panel: return "settings.nav.panel"
        case .general: return "settings.nav.general"
        }
    }

    var titleKey: String {
        switch self {
        case .menuBar: return "settings.menubar.title"
        case .panel: return "settings.panel.title"
        case .general: return "settings.general.title"
        }
    }

    var subtitleKey: String {
        switch self {
        case .menuBar: return "settings.menubar.subtitle"
        case .panel: return "settings.panel.subtitle"
        case .general: return "settings.general.subtitle"
        }
    }
}

private struct PrecisionButtonStyle: ButtonStyle {
    var emphasis: Emphasis = .secondary
    var iconOnly = false
    enum Emphasis { case primary, secondary, danger }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(foreground(pressed: configuration.isPressed))
            .frame(width: iconOnly ? 28 : nil, height: iconOnly ? 28 : nil)
            .padding(.horizontal, iconOnly ? 0 : 10)
            .padding(.vertical, iconOnly ? 0 : 5.5)
            .background(background(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: emphasis == .primary ? 0 : 1)
            )
            .opacity(configuration.isPressed ? 0.86 : 1)
    }

    private func foreground(pressed: Bool) -> Color {
        switch emphasis {
        case .primary: return .white
        case .secondary: return TrayTheme.ink
        case .danger: return TrayTheme.crimsonDeep
        }
    }

    private func background(pressed: Bool) -> Color {
        switch emphasis {
        case .primary: return pressed ? Color(red: 0.157, green: 0.176, blue: 0.196) : TrayTheme.ink
        case .secondary: return pressed ? TrayTheme.surfaceSubtle : TrayTheme.surface
        case .danger: return pressed ? TrayTheme.crimsonSoft : TrayTheme.surface
        }
    }

    private var borderColor: Color {
        switch emphasis {
        case .primary: return .clear
        case .secondary: return TrayTheme.borderStrong
        case .danger: return TrayTheme.crimsonBorder
        }
    }
}

private struct ShortcutRecorder: View {
    @ObservedObject private var i18n = L10n.shared
    @State private var monitor: Any?
    @State private var binding = Preferences.globalKey

    private var delegate: AppDelegate { NSApp.delegate as! AppDelegate }

    private func finish() {
        if let monitor = monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        delegate.hotKey?.isPaused = false
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if monitor != nil { finish(); return }
                delegate.hotKey?.isPaused = true
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.keyCode == 53 { finish(); return nil }
                    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    guard !flags.intersection([.command, .option, .control]).isEmpty else { NSSound.beep(); return nil }
                    let key = GlobalKeybindPreferences(function: false, control: flags.contains(.control),
                        command: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option),
                        capsLock: false, carbonFlags: flags.carbonFlags, characters: event.charactersIgnoringModifiers,
                        keyCode: UInt32(event.keyCode))
                    finish()
                    binding = key
                    Preferences.globalKey = key
                    delegate.setupHotKey()
                    return nil
                }
            } label: {
                HStack(spacing: 6) {
                    if monitor != nil {
                        Circle().fill(TrayTheme.crimson).frame(width: 6, height: 6)
                    }
                    Text(monitor == nil
                         ? (binding?.description ?? i18n.string("settings.panel.shortcut.record"))
                         : i18n.string("settings.panel.shortcut.recording"))
                        .font(.system(size: 12, weight: .medium, design: monitor == nil && binding != nil ? .monospaced : .default))
                        .foregroundStyle(monitor != nil ? TrayTheme.crimsonDeep : (binding == nil ? TrayTheme.inkMuted : TrayTheme.ink))
                }
                .frame(minWidth: 96)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(monitor != nil ? TrayTheme.crimsonSoft : TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(monitor != nil ? TrayTheme.crimson : TrayTheme.borderStrong, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            if binding != nil {
                Button { finish(); binding = nil; Preferences.globalKey = nil; delegate.hotKey = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(TrayTheme.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(TrayTheme.borderStrong, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(i18n.string("settings.panel.shortcut.clear"))
            }
        }
        .onDisappear { finish() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in finish() }
        .onReceive(NotificationCenter.default.publisher(for: .prefsChanged)) { _ in binding = Preferences.globalKey }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: TraySettings
    @ObservedObject private var layout = TrayLayout.shared
    @ObservedObject private var catalog = TrayCatalog.shared
    @ObservedObject private var i18n = L10n.shared

    @State private var section: SettingsSection = .menuBar
    @State private var isAutoStart = Preferences.isAutoStart
    @State private var isAutoHide = Preferences.isAutoHide
    @State private var autoHideSeconds = Preferences.numberOfSecondForAutoHide
    @State private var isShowPreference = Preferences.isShowPreference
    @State private var alwaysHiddenEnabled = Preferences.alwaysHiddenSectionEnabled
    @State private var fullStatusBar = Preferences.useFullStatusBarOnExpandEnabled
    @State private var axTrusted = AXIsProcessTrusted()
    @State private var screenTrusted = CGPreflightScreenCaptureAccess()
    @State private var draggingItemID: String?
    @State private var dropHighlightCounts: [Placement: Int] = [:]

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.6"
    }

    private var hasPermissionIssue: Bool {
        !axTrusted || !screenTrusted
    }

    private func syncGeneralPrefs() {
        isAutoStart = Preferences.isAutoStart
        isAutoHide = Preferences.isAutoHide
        autoHideSeconds = Preferences.numberOfSecondForAutoHide
        isShowPreference = Preferences.isShowPreference
        alwaysHiddenEnabled = Preferences.alwaysHiddenSectionEnabled
        fullStatusBar = Preferences.useFullStatusBarOnExpandEnabled
        axTrusted = AXIsProcessTrusted()
        screenTrusted = CGPreflightScreenCaptureAccess()
    }

    // MARK: - Sidebar (196pt)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Clearance for macOS traffic lights in fullSizeContentView (window drag zone)
            WindowDragHandle()
                .frame(height: 36)

            // Brand Lockup (window drag zone)
            HStack(spacing: 10) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clean Tray")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TrayTheme.ink)
                    Text("v\(appVersion)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(TrayTheme.inkMuted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 16)
            .background(WindowDragHandle())

            Rectangle().fill(TrayTheme.border).frame(height: 1)
                .padding(.bottom, 12)

            // Primary Navigation
            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { item in
                    let active = section == item
                    Button {
                        withAnimation(.easeOut(duration: 0.12)) { section = item }
                        syncGeneralPrefs()
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.symbolName)
                                .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? TrayTheme.ink : TrayTheme.inkSecondary)
                                .frame(width: 17, alignment: .center)
                            Text(i18n.string(item.navKey))
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? TrayTheme.ink : TrayTheme.inkSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if item == .general && hasPermissionIssue {
                                Circle().fill(TrayTheme.crimson).frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(active ? TrayTheme.surface : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(active ? TrayTheme.border : Color.clear, lineWidth: 1)
                        )
                        .overlay(alignment: .leading) {
                            if active {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(TrayTheme.crimson)
                                    .frame(width: 2.5, height: 18)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            WindowDragHandle()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(TrayTheme.border).frame(height: 1)
                .padding(.bottom, 10)

            // Permission Health Indicator
            Button {
                withAnimation(.easeOut(duration: 0.12)) { section = .general }
                syncGeneralPrefs()
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(hasPermissionIssue ? TrayTheme.crimson : TrayTheme.statusOK)
                        .frame(width: 6, height: 6)
                    Text(i18n.string(hasPermissionIssue ? "settings.health.action" : "settings.health.ready"))
                        .font(.system(size: 11.5, weight: hasPermissionIssue ? .medium : .regular))
                        .foregroundStyle(hasPermissionIssue ? TrayTheme.crimsonDeep : TrayTheme.inkMuted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hasPermissionIssue ? TrayTheme.crimsonSoft : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(hasPermissionIssue ? TrayTheme.crimsonBorder : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 6)

            // Quit App
            Button {
                NSApp.terminate(nil)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(i18n.string("settings.action.quit"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(TrayTheme.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(TrayTheme.sidebar)
    }

    // MARK: - Stage Header

    private var stageHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(i18n.string(section.titleKey))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string(section.subtitleKey))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if section == .menuBar {
                HStack(spacing: 6) {
                    Button(i18n.string("settings.menubar.arrange")) { model.arrangeNative() }
                        .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                        .help(i18n.string("settings.menubar.arrange.help"))
                    Button(i18n.string("settings.menubar.reset")) { layout.resetOrder() }
                        .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                        .disabled(layout.order.isEmpty)
                        .opacity(layout.order.isEmpty ? 0.42 : 1)
                    Button {
                        model.message = nil
                        model.messageIsWarning = false
                        syncGeneralPrefs()
                        model.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .secondary, iconOnly: true))
                    .help(i18n.string("settings.menubar.refresh.help"))
                    .disabled(model.busy)
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 60)
        .background(
            ZStack {
                Color.white.opacity(0.72)
                WindowDragHandle()
            }
        )
    }

    // MARK: - Tab 1: Menu Bar Organizer

    private var pinHint: String {
        let count = catalog.items.filter {
            $0.hidden && !$0.permanent && $0.icon != nil && layout.mirrors.contains($0.id) && !layout.displayedPins.contains($0.id)
        }.count
        var hints = [String]()
        if count > 0 { hints.append(L10n.format("settings.status.overflow", count)) }
        if catalog.missed > 0 { hints.append(L10n.format("settings.status.missed", catalog.missed)) }
        return hints.joined(separator: " ")
    }

    private func laneAccent(for zone: Placement?) -> Color {
        switch zone {
        case .pinned: return TrayTheme.crimson
        case .drawer: return TrayTheme.ink
        case .excluded: return TrayTheme.laneNeutralAccent
        case nil: return TrayTheme.laneSystemAccent
        }
    }

    private func isZoneHighlighted(_ zone: Placement) -> Bool {
        (dropHighlightCounts[zone] ?? 0) > 0
    }

    private func updateZoneHighlight(_ zone: Placement, entered: Bool) {
        let current = dropHighlightCounts[zone] ?? 0
        dropHighlightCounts[zone] = max(0, current + (entered ? 1 : -1))
    }

    private func items(for zone: Placement) -> [TrayItem] {
        let available = catalog.items.filter { $0.icon != nil }
        return layout.sorted(available.filter {
            $0.hidden && ($0.permanent ? .excluded : layout.placement(id: $0.id, behindDivider: true)) == zone
        })
    }

    private func contextMenu(for item: TrayItem, currentZone: Placement) -> NSMenu? {
        guard !item.permanent else { return nil }
        let menu = NSMenu()
        let header = NSMenuItem(title: item.caption, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(NSMenuItem.separator())
        let targets: [(Placement, String)] = [
            (.pinned, i18n.string("settings.lane.pinned")),
            (.drawer, i18n.string("settings.lane.drawer")),
            (.excluded, i18n.string("settings.lane.excluded"))
        ]
        for (targetZone, zoneTitle) in targets {
            let title = L10n.format("settings.ctx.move_to", zoneTitle)
            let menuItem = NSMenuItem(title: title, action: #selector(MenuActionProxy.invoke(_:)), keyEquivalent: "")
            menuItem.state = targetZone == currentZone ? .on : .off
            menuItem.isEnabled = targetZone != currentZone
            if targetZone != currentZone {
                let entries = self.items(for: targetZone)
                let proxy = MenuActionProxy { [model] in
                    model.drop(item, in: targetZone, on: nil, after: true, among: entries)
                }
                menuItem.target = proxy
                menuItem.representedObject = proxy
            }
            menu.addItem(menuItem)
        }
        return menu
    }

    private func drawerModeSegment(_ targetMode: TrayMode, symbol: String, titleKey: String) -> some View {
        let active = layout.mode == targetMode
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                layout.mode = targetMode
            }
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(i18n.string(titleKey))
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Color.white : TrayTheme.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(active ? TrayTheme.ink : Color.clear, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stripTileView(item: TrayItem, zone: Placement, entries: [TrayItem]) -> some View {
        let isDragging = draggingItemID == item.id
        return StatusGlyph(item: item)
            .frame(width: max(30, item.tileWidth), height: 30)
            .opacity(isDragging ? 0.26 : 1)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isDragging ? TrayTheme.crimsonSoft : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isDragging ? TrayTheme.crimson : Color.clear,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                    )
            )
            .overlay(
                TrayTarget(
                    item: item,
                    isDraggable: !item.permanent,
                    press: {},
                    drop: { source, after in
                        model.drop(source, in: zone, on: item, after: after, among: entries)
                    },
                    onDragStateChange: { active in
                        draggingItemID = active ? item.id : (draggingItemID == item.id ? nil : draggingItemID)
                        if !active { dropHighlightCounts.removeAll() }
                    },
                    onDropHighlightChange: { entered in
                        updateZoneHighlight(zone, entered: entered)
                    },
                    contextMenu: { contextMenu(for: item, currentZone: zone) }
                )
            )
    }

    private func gridTileView(item: TrayItem, zone: Placement, entries: [TrayItem], darkWell: Bool) -> some View {
        let isDragging = draggingItemID == item.id
        return VStack(spacing: 2.5) {
            StatusGlyph(item: item)
                .frame(maxWidth: 74, maxHeight: 20)
            Text(item.caption)
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(darkWell ? Color(red: 0.945, green: 0.941, blue: 0.925).opacity(0.78) : TrayTheme.ink.opacity(0.78))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .opacity(isDragging ? 0.26 : 1)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isDragging ? TrayTheme.crimsonSoft : (darkWell ? TrayTheme.darkWellTile : TrayTheme.lightWellTile))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isDragging ? TrayTheme.crimson : (darkWell ? TrayTheme.darkWellTileBorder : TrayTheme.lightWellTileBorder),
                    style: isDragging ? StrokeStyle(lineWidth: 1, dash: [3, 2]) : StrokeStyle(lineWidth: 1)
                )
        )
        .overlay(
            TrayTarget(
                item: item,
                isDraggable: !item.permanent,
                press: {},
                drop: { source, after in
                    model.drop(source, in: zone, on: item, after: after, among: entries)
                },
                onDragStateChange: { active in
                    draggingItemID = active ? item.id : (draggingItemID == item.id ? nil : draggingItemID)
                    if !active { dropHighlightCounts.removeAll() }
                },
                onDropHighlightChange: { entered in
                    updateZoneHighlight(zone, entered: entered)
                },
                contextMenu: { contextMenu(for: item, currentZone: zone) }
            )
        )
    }

    private func editableLaneCard(
        zone: Placement,
        titleKey: String,
        descKey: String,
        emptyKey: String,
        darkWell: Bool,
        pinnedCount: Int = 0
    ) -> some View {
        let items = self.items(for: zone)
        let isDrawer = zone == .drawer
        let isGrid = isDrawer && layout.mode == .grid
        let highlighted = isZoneHighlighted(zone)

        let wellFill: Color = {
            if highlighted { return darkWell ? TrayTheme.darkWellDrop : TrayTheme.lightWellDrop }
            return darkWell ? TrayTheme.darkWell : TrayTheme.lightWell
        }()
        let wellBorder: Color = highlighted
            ? TrayTheme.crimson
            : (darkWell ? TrayTheme.darkWellBorder : TrayTheme.lightWellBorder)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(laneAccent(for: zone))
                    .frame(width: 3, height: 12)
                Text(i18n.string(titleKey))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string(descKey))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if isDrawer && layout.includePinned && pinnedCount > 0 {
                    Text(L10n.format("settings.lane.drawer.plus_pinned", pinnedCount))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(TrayTheme.crimsonDeep)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(TrayTheme.crimsonSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(TrayTheme.crimsonBorder, lineWidth: 1))
                }
                if isDrawer {
                    HStack(spacing: 2) {
                        drawerModeSegment(.compact, symbol: "rectangle.split.3x1", titleKey: "settings.panel.mode.compact")
                        drawerModeSegment(.grid, symbol: "square.grid.2x2", titleKey: "settings.panel.mode.grid")
                    }
                    .padding(2)
                    .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(TrayTheme.border, lineWidth: 1))
                }
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(TrayTheme.inkSecondary)
                    .frame(minWidth: 22)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(TrayTheme.border, lineWidth: 1))
            }

            // Adaptive Optical Preview Well (protects catalog.bright light/dark icons)
            Group {
                if isGrid {
                    let rowCount = max(2, (items.count + 4) / 5)
                    let targetSlots = items.isEmpty ? 0 : rowCount * 5
                    let trailingEmpty = max(0, targetSlots - items.count)
                    let wellHeight: CGFloat = min(156, CGFloat(min(rowCount, 3)) * 44 + CGFloat(max(0, min(rowCount, 3) - 1)) * 5 + 14)

                    ZStack(alignment: .topLeading) {
                        TrayTarget(
                            item: nil,
                            isDraggable: false,
                            press: {},
                            drop: { source, _ in
                                model.drop(source, in: zone, on: nil, after: true, among: items)
                            },
                            onDropHighlightChange: { entered in
                                updateZoneHighlight(zone, entered: entered)
                            }
                        )
                        if items.isEmpty {
                            Text(i18n.string(emptyKey))
                                .font(.system(size: 11.5))
                                .foregroundStyle(darkWell ? Color(red: 0.945, green: 0.941, blue: 0.925).opacity(0.48) : TrayTheme.inkMuted)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .allowsHitTesting(false)
                        } else {
                            ScrollView(.vertical, showsIndicators: rowCount > 3) {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
                                    ForEach(items) { item in
                                        gridTileView(item: item, zone: zone, entries: items, darkWell: darkWell)
                                    }
                                    ForEach(0..<trailingEmpty, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                darkWell ? TrayTheme.darkWellEmptySlot : TrayTheme.lightWellEmptySlot,
                                                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                                            )
                                            .frame(height: 44)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .padding(7)
                            }
                        }
                    }
                    .frame(height: wellHeight)
                } else {
                    ZStack(alignment: .leading) {
                        TrayTarget(
                            item: nil,
                            isDraggable: false,
                            press: {},
                            drop: { source, _ in
                                model.drop(source, in: zone, on: nil, after: true, among: items)
                            },
                            onDropHighlightChange: { entered in
                                updateZoneHighlight(zone, entered: entered)
                            }
                        )
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 2) {
                                ForEach(items) { item in
                                    stripTileView(item: item, zone: zone, entries: items)
                                }
                                if items.isEmpty {
                                    Text(i18n.string(emptyKey))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(darkWell ? Color(red: 0.945, green: 0.941, blue: 0.925).opacity(0.48) : TrayTheme.inkMuted)
                                        .padding(.leading, 6)
                                        .allowsHitTesting(false)
                                }
                            }
                            .padding(.horizontal, 6)
                            .frame(minHeight: 34)
                        }
                    }
                    .frame(height: 34)
                }
            }
            .environment(\.colorScheme, darkWell ? .dark : .light)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(wellBorder, lineWidth: 1)
            )
        }
        .padding(.horizontal, 11)
        .padding(.top, 7)
        .padding(.bottom, 8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(TrayTheme.surface)
                TrayTarget(
                    item: nil,
                    isDraggable: false,
                    press: {},
                    drop: { source, _ in
                        model.drop(source, in: zone, on: nil, after: true, among: items)
                    },
                    onDropHighlightChange: { entered in
                        updateZoneHighlight(zone, entered: entered)
                    }
                )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(highlighted ? TrayTheme.crimson : TrayTheme.border, lineWidth: highlighted ? 1.5 : 1)
        )
        .shadow(color: highlighted ? TrayTheme.crimson.opacity(0.14) : .clear, radius: 4, x: 0, y: 0)
    }

    private func systemLaneCard(darkWell: Bool) -> some View {
        let items = catalog.items.filter { $0.icon != nil && !$0.hidden && !$0.permanent }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(TrayTheme.laneSystemAccent)
                    .frame(width: 3, height: 12)
                Text(i18n.string("settings.lane.system"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string("settings.lane.system.desc"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .font(.system(size: 9, weight: .medium))
                    Text(i18n.string("settings.lane.system.readonly"))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(TrayTheme.inkMuted)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(TrayTheme.borderSubtle, lineWidth: 1))
                .fixedSize()
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(TrayTheme.inkSecondary)
                    .frame(minWidth: 22)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(TrayTheme.border, lineWidth: 1))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(items) { item in
                        StatusGlyph(item: item)
                            .frame(width: max(26, item.tileWidth), height: 28)
                            .opacity(0.9)
                            .overlay(
                                TrayTarget(
                                    item: item,
                                    isDraggable: false,
                                    press: {
                                        model.message = i18n.string("settings.msg.system_readonly")
                                        model.messageIsWarning = true
                                    },
                                    drop: { _, _ in
                                        model.message = i18n.string("settings.msg.system_readonly")
                                        model.messageIsWarning = true
                                    }
                                )
                            )
                    }
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 34)
            }
            .frame(height: 34)
            .environment(\.colorScheme, darkWell ? .dark : .light)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(darkWell ? TrayTheme.darkWellReadonly : TrayTheme.lightWellReadonly)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(darkWell ? TrayTheme.darkWellReadonlyBorder : TrayTheme.lightWellBorder, lineWidth: 1)
            )
        }
        .padding(.horizontal, 11)
        .padding(.top, 7)
        .padding(.bottom, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.68))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(TrayTheme.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.message = i18n.string("settings.msg.system_readonly")
            model.messageIsWarning = true
        }
    }

    @ViewBuilder
    private func issueCard(_ issue: String) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if !layout.useImages {
                Text(i18n.string("settings.issue.off.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string("settings.issue.off.desc"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(TrayTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(i18n.string("settings.issue.off.enable")) {
                        model.enableImages(true)
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .primary))
                }
            } else if TrayItems.sessionActive && !AXIsProcessTrusted() {
                Text(i18n.string("settings.issue.ax.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string("settings.issue.ax.desc"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(TrayTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(i18n.string("settings.issue.ax.request")) {
                        if TrayAccessibility.request() {
                            syncGeneralPrefs()
                            model.refresh()
                        }
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .primary))
                    Button(i18n.string("settings.issue.ax.open")) {
                        TrayAccessibility.openSettings()
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                    Button(i18n.string("settings.action.reveal_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                }
                Text(i18n.string("settings.issue.ax.footnote"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(i18n.string("settings.issue.generic.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TrayTheme.ink)
                Text(issue)
                    .font(.system(size: 12.5))
                    .foregroundStyle(TrayTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(i18n.string("settings.issue.ax.open")) {
                        TrayAccessibility.openScreenRecordingSettings()
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .primary))
                    Button(i18n.string("settings.action.reveal_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
        .padding(.trailing, 18)
        .padding(.leading, 20)
        .background(TrayTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(TrayTheme.crimson)
                .frame(width: 3)
                .padding(.vertical, 2)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(TrayTheme.border, lineWidth: 1)
        )
    }

    private var menuBarContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let issue = catalog.issue {
                issueCard(issue)
                Spacer(minLength: 0)
            } else {
                let darkWell = catalog.bright
                let pinnedCount = items(for: .pinned).count
                let hasSystemLane = catalog.items.contains(where: { !$0.hidden && !$0.permanent && $0.icon != nil })

                VStack(spacing: 7) {
                    if hasSystemLane {
                        systemLaneCard(darkWell: darkWell)
                    }
                    editableLaneCard(
                        zone: .pinned,
                        titleKey: "settings.lane.pinned",
                        descKey: "settings.lane.pinned.desc",
                        emptyKey: "settings.lane.pinned.empty",
                        darkWell: darkWell
                    )
                    editableLaneCard(
                        zone: .drawer,
                        titleKey: "settings.lane.drawer",
                        descKey: layout.mode == .grid ? "settings.lane.drawer.desc.grid" : "settings.lane.drawer.desc.compact",
                        emptyKey: "settings.lane.drawer.empty",
                        darkWell: darkWell,
                        pinnedCount: pinnedCount
                    )
                    editableLaneCard(
                        zone: .excluded,
                        titleKey: "settings.lane.excluded",
                        descKey: "settings.lane.excluded.desc",
                        emptyKey: "settings.lane.excluded.empty",
                        darkWell: darkWell
                    )
                }
                .allowsHitTesting(!model.busy)

                Spacer(minLength: 0)

                // Bottom Status Strip (hairline footer in normal state, soft crimson pill on warning)
                let statusText = model.message ?? (pinHint.isEmpty ? i18n.string("settings.status.synced") : pinHint)
                let isWarn = model.messageIsWarning || (model.message == nil && !pinHint.isEmpty)

                Group {
                    if isWarn {
                        HStack(spacing: 7) {
                            Circle().fill(TrayTheme.crimson).frame(width: 5.5, height: 5.5)
                            Text(statusText)
                                .font(.system(size: 11.5))
                                .foregroundStyle(TrayTheme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(TrayTheme.crimsonSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(TrayTheme.crimsonBorder, lineWidth: 1))
                    } else {
                        VStack(spacing: 0) {
                            Rectangle().fill(TrayTheme.borderSubtle).frame(height: 1)
                            HStack(spacing: 7) {
                                Circle().fill(TrayTheme.inkMuted).frame(width: 5, height: 5)
                                Text(statusText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(TrayTheme.inkMuted)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 8)
                            .padding(.horizontal, 2)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Panel & Behavior

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                sectionHeading("settings.panel.section.drawer")

                VStack(spacing: 0) {
                    prefToggleRow(
                        titleKey: "settings.panel.show_icons",
                        subtitleKey: "settings.panel.show_icons.sub",
                        isOn: Binding(get: { layout.useImages }, set: model.enableImages),
                        disabled: model.busy
                    )
                    rowDivider
                    prefToggleRow(
                        titleKey: "settings.panel.include_pinned",
                        subtitleKey: "settings.panel.include_pinned.sub",
                        isOn: $layout.includePinned
                    )
                }
                .groupCardStyle()
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionHeading("settings.panel.section.trigger")

                VStack(spacing: 0) {
                    // Shortcut Row
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i18n.string("settings.panel.shortcut"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TrayTheme.ink)
                            Text(i18n.string("settings.panel.shortcut.sub"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(TrayTheme.inkMuted)
                        }
                        Spacer(minLength: 8)
                        ShortcutRecorder()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)

                    rowDivider

                    // Auto-collapse + Delay Selector
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i18n.string("settings.panel.autohide"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TrayTheme.ink)
                            Text(i18n.string("settings.panel.autohide.sub"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(TrayTheme.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if isAutoHide {
                            HStack(spacing: 2) {
                                ForEach([5.0, 10.0, 15.0, 30.0, 60.0], id: \.self) { sec in
                                    let selected = Int(autoHideSeconds) == Int(sec)
                                    Button {
                                        autoHideSeconds = sec
                                        Preferences.numberOfSecondForAutoHide = sec
                                    } label: {
                                        Text(sec == 60 ? "1m" : "\(Int(sec))s")
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundStyle(selected ? .white : TrayTheme.inkSecondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(selected ? TrayTheme.ink : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(TrayTheme.border, lineWidth: 1))
                        }
                        Toggle("", isOn: Binding(
                            get: { isAutoHide },
                            set: { isAutoHide = $0; Preferences.isAutoHide = $0 }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(TrayTheme.crimson)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)

                    rowDivider

                    prefToggleRow(
                        titleKey: "settings.panel.always_hidden",
                        subtitleKey: "settings.panel.always_hidden.sub",
                        isOn: Binding(
                            get: { alwaysHiddenEnabled },
                            set: { alwaysHiddenEnabled = $0; Preferences.alwaysHiddenSectionEnabled = $0 }
                        )
                    )

                    rowDivider

                    prefToggleRow(
                        titleKey: "settings.panel.full_bar",
                        subtitleKey: "settings.panel.full_bar.sub",
                        isOn: Binding(
                            get: { fullStatusBar },
                            set: { fullStatusBar = $0; Preferences.useFullStatusBarOnExpandEnabled = $0 }
                        )
                    )
                }
                .groupCardStyle()
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Tab 3: General & System

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                sectionHeading("settings.general.section.startup")

                VStack(spacing: 0) {
                    prefToggleRow(
                        titleKey: "settings.general.autostart",
                        subtitleKey: "settings.general.autostart.sub",
                        isOn: Binding(
                            get: { isAutoStart },
                            set: { isAutoStart = $0; Preferences.isAutoStart = $0 }
                        )
                    )

                    rowDivider

                    prefToggleRow(
                        titleKey: "settings.general.show_pref",
                        subtitleKey: "settings.general.show_pref.sub",
                        isOn: Binding(
                            get: { isShowPreference },
                            set: { isShowPreference = $0; Preferences.isShowPreference = $0 }
                        )
                    )

                    rowDivider

                    // Interface Language Picker
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i18n.string("settings.general.language"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(TrayTheme.ink)
                            Text(i18n.string("settings.general.language.sub"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(TrayTheme.inkMuted)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 2) {
                            languageSegment(.system, key: "settings.general.language.system")
                            languageSegment(.zhHans, key: "settings.general.language.zh")
                            languageSegment(.en, key: "settings.general.language.en")
                        }
                        .padding(2)
                        .background(TrayTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(TrayTheme.border, lineWidth: 1))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)
                }
                .groupCardStyle()
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionHeading("settings.general.section.permissions")

                VStack(spacing: 0) {
                    permissionRow(
                        titleKey: "settings.perm.screen",
                        subtitleKey: "settings.perm.screen.sub",
                        granted: screenTrusted,
                        action: {
                            TrayAccessibility.openScreenRecordingSettings()
                        }
                    )

                    rowDivider

                    permissionRow(
                        titleKey: "settings.perm.ax",
                        subtitleKey: "settings.perm.ax.sub",
                        granted: axTrusted,
                        action: {
                            if axTrusted {
                                TrayAccessibility.openSettings()
                            } else {
                                if TrayAccessibility.request() {
                                    syncGeneralPrefs()
                                    model.refresh()
                                } else {
                                    TrayAccessibility.openSettings()
                                }
                            }
                        }
                    )
                }
                .groupCardStyle()

                HStack(spacing: 12) {
                    Text(i18n.string("settings.general.footer_hint"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(TrayTheme.inkMuted)
                    Spacer(minLength: 8)
                    Button(i18n.string("settings.action.reveal_finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .buttonStyle(PrecisionButtonStyle(emphasis: .secondary))
                }
                .padding(.top, 4)
                .padding(.horizontal, 2)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Shared Building Blocks

    private func sectionHeading(_ key: String) -> some View {
        Text(i18n.string(key))
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(TrayTheme.inkSecondary)
            .padding(.leading, 2)
    }

    private var rowDivider: some View {
        Rectangle().fill(TrayTheme.borderSubtle).frame(height: 1)
    }

    private func languageSegment(_ lang: AppLanguage, key: String) -> some View {
        let active = i18n.language == lang
        return Button {
            i18n.language = lang
        } label: {
            Text(i18n.string(key))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? .white : TrayTheme.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? TrayTheme.ink : Color.clear, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func prefToggleRow(
        titleKey: String,
        subtitleKey: String,
        isOn: Binding<Bool>,
        disabled: Bool = false
    ) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(i18n.string(titleKey))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string(subtitleKey))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(TrayTheme.crimson)
                .disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
    }

    private func permissionRow(
        titleKey: String,
        subtitleKey: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(i18n.string(titleKey))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TrayTheme.ink)
                Text(i18n.string(subtitleKey))
                    .font(.system(size: 11.5))
                    .foregroundStyle(TrayTheme.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Circle()
                    .fill(granted ? TrayTheme.statusOK : TrayTheme.crimson)
                    .frame(width: 6, height: 6)
                Text(i18n.string(granted ? "settings.perm.granted" : "settings.perm.missing"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(granted ? TrayTheme.statusOK : TrayTheme.crimsonDeep)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(granted ? TrayTheme.statusOKSoft : TrayTheme.crimsonSoft)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(granted ? TrayTheme.statusOKBorder : TrayTheme.crimsonBorder, lineWidth: 1)
            )

            Button(i18n.string(granted ? "settings.perm.open_settings" : "settings.perm.request"), action: action)
                .buttonStyle(PrecisionButtonStyle(emphasis: granted ? .secondary : .primary))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar

            Rectangle().fill(TrayTheme.border).frame(width: 1)

            VStack(spacing: 0) {
                stageHeader
                Rectangle().fill(TrayTheme.border).frame(height: 1)

                Group {
                    switch section {
                    case .menuBar:
                        menuBarContent
                    case .panel:
                        panelContent
                    case .general:
                        generalContent
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TrayTheme.canvas)
        }
        .ignoresSafeArea(.all, edges: .top)
        .frame(width: 760, height: 556)
        .background(TrayTheme.canvas)
        .preferredColorScheme(.light)
        .onAppear { syncGeneralPrefs() }
        .onReceive(NotificationCenter.default.publisher(for: .prefsChanged)) { _ in syncGeneralPrefs() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in syncGeneralPrefs() }
    }
}

private extension View {
    func groupCardStyle() -> some View {
        self
            .background(TrayTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(TrayTheme.border, lineWidth: 1)
            )
    }
}
