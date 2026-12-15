import SwiftUI
import HotKey

@MainActor
final class TraySettings: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = TraySettings()
    private var window: NSWindow?
    @Published var message: String?
    @Published var busy = false
    @Published var trusted = false
    @Published var captureAllowed = false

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
            window = panel
        }
        if window?.isVisible == false { window?.center() }
        window?.bringToFront()
        message = nil
        refresh()
    }

    func refresh() {
        guard !busy, window?.isVisible == true else { return }
        trusted = AXIsProcessTrusted()
        captureAllowed = CGPreflightScreenCaptureAccess()
        guard let geometry = controller.geometry else { return }
        TrayCatalog.shared.refresh(geometry, scope: .settings)
    }

    func arrangeNative() {
        window?.orderOut(nil)
        controller.beginArranging()
    }

    func drop(_ source: TrayItem, in placement: Placement, on target: TrayItem?, among entries: [TrayItem]) {
        guard !busy else { return }
        let layout = TrayLayout.shared
        let ids = entries.map(\.id)
        message = nil
        if source.permanent {
            message = "此项在永久隐藏区。点“整理菜单栏”，按住 ⌘ 把它拖回右侧。"
            return
        }
        if ids.contains(source.id) {
            if let destination = target?.id ?? ids.last {
                layout.move(source.id, to: destination, visible: ids)
            }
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
                    layout.move(source.id, to: target.id, visible: ids + [source.id])
                } else if let last = ids.last {
                    layout.move(source.id, to: last, visible: [source.id] + ids)
                }
                controller.syncPins()
            } else {
                message = "macOS 没有移动「\(source.caption)」。点“整理菜单栏”试试 ⌘ 拖动。时钟等系统项可能固定。"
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
    @ObservedObject private var catalog = TrayCatalog.shared

    private func lane(_ zone: Placement?, title: String) -> some View {
        let items = zone == nil ? catalog.items.filter { !$0.hidden && !$0.permanent } :
            layout.sorted(catalog.items.filter {
                $0.hidden && ($0.permanent ? .excluded : layout.placement(id: $0.id, behindDivider: true)) == zone
            })
        let dark = catalog.bright
        return HStack(spacing: 10) {
            Text(title).font(.callout).frame(width: 62, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        StatusGlyph(item: item)
                            .frame(width: item.tileWidth, height: 34)
                            .overlay(TrayTarget(item: item, press: {}, drop: { source in
                                if let zone = zone { model.drop(source, in: zone, on: item, among: items) }
                                else { model.message = "系统栏由 macOS 排列。按住 ⌘ 直接在屏幕顶部拖动图标。" }
                            }))
                    }
                    if let zone = zone {
                        ZStack {
                            if items.isEmpty {
                                Text("拖到这里").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: max(36, 468 - items.reduce(CGFloat(0)) { $0 + $1.tileWidth }), height: 34)
                        .overlay(TrayTarget(item: nil, press: {}, drop: {
                            model.drop($0, in: zone, on: nil, among: items)
                        }))
                    }
                }
            }
            .padding(.horizontal, 6).frame(height: 40)
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(dark ? Color(white: 0.19) : Color(white: 0.99), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var pinHint: String {
        let count = catalog.items.filter { $0.hidden && !$0.permanent && layout.mirrors.contains($0.id) && !layout.displayedPins.contains($0.id) }.count
        if count > 0 { return "常驻区空间不足，后面 \(count) 项已放入下拉面板。把最常用的拖到最左边。" }
        return "按顺序从左往右常驻，放不下的保留在下拉面板。系统栏的顺序用 ⌘ 在屏幕顶部拖动。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("展开方式")
                Spacer()
                Picker("展开方式", selection: $layout.mode) {
                    Text("紧凑单行").tag(TrayMode.compact)
                    Text("应用网格").tag(TrayMode.grid)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 208)
            }
            HStack {
                Text("全局快捷键")
                Spacer()
                ShortcutRecorder()
            }
            HStack {
                Toggle("显示托盘图标", isOn: Binding(get: { layout.useImages && model.captureAllowed }, set: { enabled in
                    layout.useImages = enabled
                    if enabled && !CGPreflightScreenCaptureAccess() { TrayPanel.authorize(screen: true) }
                    if !enabled { catalog.clearImages() }
                    model.refresh()
                }))
                Spacer()
                Toggle("紧凑模式也显示常驻项", isOn: $layout.includePinned)
            }
            Text(model.captureAllowed && layout.useImages ?
                 "打开面板或设置时读取图标窗口。关闭此选项可改用文字。" :
                 "当前使用文字。只有显示真实托盘图标才需要屏幕录制权限。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Text("图标位置").font(.headline)
                Spacer()
                Button("重置排序") { layout.resetOrder() }.disabled(layout.order.isEmpty)
                Button { model.message = nil; model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .help("刷新图标").disabled(model.busy)
            }.padding(.top, 4)
            if model.trusted {
                VStack(spacing: 8) {
                    lane(.pinned, title: "常驻")
                    lane(.drawer, title: "收纳")
                    lane(.excluded, title: "完全隐藏")
                    lane(nil, title: "系统栏")
                }.allowsHitTesting(!model.busy)
                Text(model.message ?? pinHint).font(.callout)
                    .foregroundStyle(model.message == nil ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true).frame(height: 32, alignment: .topLeading)
            } else {
                Text("开启辅助功能后即可查看、点击和排列菜单栏项目。")
                Button("打开辅助功能设置") { TrayPanel.authorize() }
            }
            Spacer(minLength: 0)
            HStack {
                Button("整理菜单栏") { model.arrangeNative() }
                    .help("暂时展开屏幕顶部的图标。按住 ⌘ 拖过竖线，左边收纳，右边常驻。")
                Button("通用设置…") { PreferencesWindowController.shared.window?.bringToFront() }
                Spacer()
                Button("退出 Clean Tray") { NSApp.terminate(nil) }
            }
        }
        .padding(20).frame(width: 600, height: 504)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.trusted != AXIsProcessTrusted() || model.captureAllowed != CGPreflightScreenCaptureAccess() {
                model.refresh()
            }
        }
    }
}
