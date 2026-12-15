import SwiftUI
import HotKey

@MainActor
final class TraySettings: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = TraySettings()
    private var window: NSWindow?
    private var generation = UUID()
    @Published var entries: [TrayItem] = []
    @Published var message: String?
    @Published var busy = false
    @Published var trusted = false

    private var controller: StatusBarController {
        (NSApp.delegate as! AppDelegate).statusBarController
    }

    func open() {
        if window == nil {
            let view = NSHostingController(rootView: SettingsView(model: self))
            let panel = NSWindow(contentViewController: view)
            panel.title = "Clean Tray 设置"
            panel.styleMask = [.closable, .titled, .miniaturizable]
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.center()
            if let frame = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
            }
            window = panel
        }
        window?.bringToFront()
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        generation = UUID()
        entries = []
    }

    func refresh() {
        guard !busy, window?.isVisible == true else { return }
        trusted = AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
        guard trusted, let geometry = controller.geometry else { entries = []; return }
        let id = UUID()
        generation = id
        let ltr = Constant.isUsingLTRLanguage
        Task.detached(priority: .userInitiated) {
            let raw = TrayItems.read(separator: geometry.0, permanent: geometry.1, ltr: ltr)
            let fresh = await TrayItems.capture(raw)
            await self.accept(fresh, id: id)
        }
    }

    private func accept(_ fresh: [TrayItem], id: UUID) async {
        while generation == id && NSEvent.pressedMouseButtons != 0 {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard generation == id else { return }
        entries = fresh
    }

    func apply(_ placement: Placement, to item: TrayItem) {
        guard !busy else { return }
        if item.permanent {
            message = "此图标在第二条分隔线外。右键点箭头，选择“切换分隔线”，再按住 ⌘ 将图标拖回来。"
            return
        }
        message = nil
        generation = UUID()
        busy = true
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            let wantsPin = placement == .pinned
            var moved = true
            if !item.hidden && !wantsPin {
                moved = await controller.relocate(item, pinned: wantsPin)
            }
            if moved {
                TrayLayout.shared.setExcluded(item.id, placement == .excluded)
                TrayLayout.shared.setMirrored(item.id, wantsPin && item.hidden)
                controller.syncPins()
            } else {
                message = "系统未移动「\(item.caption)」。可按住 ⌘ 拖过分隔线后刷新。部分系统图标位置固定。"
            }
            try? await Task.sleep(nanoseconds: 280_000_000)
            busy = false
            refresh()
        }
    }
}

private struct ShortcutRecorder: View {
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
            Button(monitor == nil ? binding?.description ?? "录制快捷键" : "请按组合键…") {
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
            }
            if binding != nil {
                Button { finish(); binding = nil; Preferences.globalKey = nil; delegate.hotKey = nil }
                label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("清除快捷键")
            }
        }.onDisappear { finish() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in finish() }
            .onReceive(NotificationCenter.default.publisher(for: .prefsChanged)) { _ in binding = Preferences.globalKey }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: TraySettings
    @ObservedObject private var layout = TrayLayout.shared

    private func lane(_ zone: Placement) -> some View {
        let items = layout.sorted(model.entries.filter {
            ($0.permanent ? .excluded : layout.placement(id: $0.id, behindDivider: $0.hidden)) == zone
        })
        let light = TrayItems.lightGlyphs(model.entries)
        return HStack(spacing: 8) {
            Text(zone.rawValue).font(.callout).frame(width: 56, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        StatusGlyph(item: item)
                            .frame(width: min(148, max(28, item.width * 0.94)), height: 34)
                            .overlay(TrayTarget(item: item, press: {}, drop: { source in
                                if items.contains(where: { $0.id == source.id }) {
                                    layout.move(source.id, to: item.id, visible: items.map(\.id))
                                } else { model.apply(zone, to: source) }
                            }))
                    }
                    Color.clear.frame(width: max(36, 460 - items.reduce(CGFloat(0)) {
                        $0 + min(148, max(28, $1.width * 0.94))
                    }), height: 34)
                    .overlay(TrayTarget(item: nil, press: {}, drop: { source in
                        if let last = items.last, items.contains(where: { $0.id == source.id }) {
                            layout.move(source.id, to: last.id, visible: items.map(\.id))
                        } else { model.apply(zone, to: source) }
                    }))
                }
            }.padding(.horizontal, 6).frame(height: 40)
                .background(light ? Color(white: 0.20) : Color(white: 0.94), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.secondary.opacity(0.18)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("展开方式")
                Spacer()
                Picker("展开方式", selection: $layout.mode) {
                    Text("紧凑单行").tag(TrayMode.compact)
                    Text("应用网格").tag(TrayMode.grid)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 202)
            }
            HStack {
                Text("全局快捷键")
                Spacer()
                ShortcutRecorder()
            }
            Toggle("紧凑模式也显示常驻图标", isOn: $layout.includePinned)
            Divider()
            HStack {
                Text("图标位置").font(.headline)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("重置排序") { layout.resetOrder() }.disabled(layout.order.isEmpty)
                Button { model.message = nil; model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("刷新图标").disabled(model.busy)
            }
            if model.trusted {
                VStack(spacing: 8) {
                    lane(.pinned)
                    lane(.drawer)
                    lane(.excluded)
                }.allowsHitTesting(!model.busy)
                Text(model.message ?? "拖动图标排序或换行。也可以按住 ⌥ 点菜单栏箭头，再按住 ⌘ 将图标拖过分隔线。")
                    .font(.callout).foregroundStyle(model.message == nil ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true).frame(height: 34, alignment: .topLeading)
            } else {
                Button("授权读取菜单栏图标…") { TrayPanel.authorize() }
            }
            Spacer(minLength: 0)
            HStack {
                Button("通用设置…") { PreferencesWindowController.shared.window?.bringToFront() }
                Spacer()
                Button("退出 Clean Tray") { NSApp.terminate(nil) }
            }
        }
        .padding(20).frame(width: 588, height: 432)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.trusted { model.refresh() }
        }
    }
}
