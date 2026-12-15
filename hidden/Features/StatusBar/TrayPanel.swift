import AppKit
import SwiftUI

// A private, in-process drag. Nothing identifying the status item is put on a public pasteboard.
struct TrayTarget: NSViewRepresentable {
    var item: TrayItem?
    var press: () -> Void
    var drop: (TrayItem) -> Void

    func makeNSView(context: Context) -> Target { Target(frame: .zero) }
    func updateNSView(_ view: Target, context: Context) {
        view.item = item
        view.press = press
        view.drop = drop
        view.toolTip = item?.name
        view.setAccessibilityLabel(item?.name)
        view.setAccessibilityElement(item != nil)
    }

    final class Target: NSView, NSDraggingSource {
        private static let type = NSPasteboard.PasteboardType("io.github.KasparChen.CleanTray.local")
        var item: TrayItem?
        var press: (() -> Void)?
        var drop: ((TrayItem) -> Void)?
        private var originalItem: TrayItem?
        private var origin: NSPoint?
        private var tracking: NSTrackingArea?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 6
            registerForDraggedTypes([Self.type])
            setAccessibilityRole(.button)
        }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func accessibilityPerformPress() -> Bool { press?(); return true }
        override func updateTrackingAreas() {
            if let old = tracking { removeTrackingArea(old) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
            super.updateTrackingAreas()
        }
        override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor }
        override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }
        override func mouseDown(with event: NSEvent) { originalItem = item; origin = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            defer { origin = nil }
            if origin != nil && originalItem?.id == item?.id && bounds.contains(convert(event.locationInWindow, from: nil)) { press?() }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start = origin, let item = originalItem, item.id == self.item?.id,
                  hypot(start.x - event.locationInWindow.x, start.y - event.locationInWindow.y) > 3 else { return }
            origin = nil
            let data = NSPasteboardItem()
            data.setString("move", forType: Self.type)
            let drag = NSDraggingItem(pasteboardWriter: data)
            let image = item.icon ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)
            let size = NSSize(width: min(bounds.width, image?.size.width ?? 22), height: min(34, bounds.height))
            drag.setDraggingFrame(NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                        width: size.width, height: size.height), contents: image)
            beginDraggingSession(with: [drag], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let source = sender.draggingSource as? Target, source !== self, source.window === window else { return [] }
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
            return .move
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { layer?.backgroundColor = nil }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            layer?.backgroundColor = nil
            guard let source = sender.draggingSource as? Target, source.window === window,
                  let item = source.originalItem else { return false }
            drop?(item)
            return true
        }
    }
}

struct StatusGlyph: View {
    let item: TrayItem
    var body: some View {
        if let icon = item.icon {
            Image(nsImage: icon).resizable().scaledToFit().accessibilityHidden(true)
        } else {
            Image(systemName: "questionmark").help(item.name)
        }
    }
}

private struct TrayView: View {
    let items: [TrayItem]?
    let trusted: Bool
    let error: String?
    let heightLimit: CGFloat
    let widthLimit: CGFloat
    let select: (TrayItem) -> Void
    let settings: () -> Void
    let authorize: () -> Void
    let toggleBar: () -> Void
    @ObservedObject private var layout = TrayLayout.shared

    private var compact: Bool { layout.mode == .compact }
    private func width(_ item: TrayItem) -> CGFloat { min(180, max(26, item.width * 0.91)) }

    private func tiles(_ shown: [TrayItem]) -> some View {
        ForEach(shown) { item in
            VStack(spacing: 0) {
                StatusGlyph(item: item)
                    .frame(width: compact ? width(item) : 74, height: 34)
                if !compact {
                    Text(item.caption).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(width: compact ? width(item) : 78, height: compact ? 34 : 60)
            .overlay(TrayTarget(item: item, press: { select(item) }, drop: { source in
                layout.move(source.id, to: item.id, visible: shown.map(\.id))
            }))
        }
    }

    var body: some View {
        let shown = layout.sorted((items ?? []).filter { layout.visible(id: $0.id, behindDivider: $0.hidden) })
        if !trusted || error != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Clean Tray").font(.headline)
                Text(error ?? (AXIsProcessTrusted() ?
                    "允许屏幕录制后，Clean Tray 才能显示各应用的菜单栏图标。仅截取图标窗口，图像不写入磁盘。" :
                    "请允许 Clean Tray 通过辅助功能读取和点击菜单栏图标。"))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if !trusted { Button("打开系统设置", action: authorize) }
                    Button("展开原菜单栏", action: toggleBar)
                }
            }.padding(16).frame(width: 350)
        } else if items == nil || shown.isEmpty {
            HStack {
                if items == nil { ProgressView().controlSize(.small) }
                else { Button("设置收纳图标…", action: settings) }
            }.padding(10)
        } else if compact {
            let total = shown.reduce(CGFloat(0)) { $0 + width($1) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) { tiles(shown) }
            }.frame(width: min(widthLimit - 12, ceil(total)), height: 34)
                .padding(.horizontal, 6).padding(.vertical, 2)
        } else {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 2), count: 5), spacing: 2) {
                    tiles(shown)
                }.padding(.vertical, 8)
            }.frame(width: 418, height: min(CGFloat(((shown.count + 4) / 5) * 62 + 14), heightLimit))
        }
    }
}

final class TrayPanel: NSPanel {
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private var request = UUID()
    private var capture: Task<Void, Never>?
    var onSelect: ((TrayItem) -> Void)?
    var onToggleBar: (() -> Void)?
    var onClose: (() -> Void)?

    var isOpening: Bool { localMonitor != nil }

    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        level = .popUpMenu
        collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        setAccessibilityTitle("Clean Tray")
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    static func authorize() {
        if AXIsProcessTrusted() {
            _ = CGRequestScreenCaptureAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func dismiss() {
        capture?.cancel()
        request = UUID()
        if let monitor = outsideMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localMonitor { NSEvent.removeMonitor(monitor) }
        outsideMonitor = nil
        localMonitor = nil
        orderOut(nil)
        contentView = nil
        onClose?()
    }

    func show(from button: NSStatusBarButton, separator: CGRect, permanent: CGRect?, error: String? = nil) {
        guard let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        let anchor = window.frame
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 0)
        let top = min(anchor.minY, bounds.maxY) - 6
        let trusted = AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
        let current = UUID()
        request = current
        let render: ([TrayItem]?) -> Void = { [weak self] entries in
            guard let self = self, self.request == current else { return }
            let view = TrayView(items: entries, trusted: trusted, error: error, heightLimit: top - bounds.minY - 60, widthLimit: bounds.width,
                select: { [weak self] in self?.dismiss(); self?.onSelect?($0) },
                settings: { [weak self] in self?.dismiss(); Util.showPrefWindow() },
                authorize: { [weak self] in
                    self?.dismiss()
                    TrayPanel.authorize()
                },
                toggleBar: { [weak self] in self?.dismiss(); self?.onToggleBar?() })
            if let entries = entries {
                self.appearance = NSAppearance(named: TrayItems.lightGlyphs(entries) ? .darkAqua : .aqua)
            }
            let host = NSHostingView(rootView: view)
            let size = host.fittingSize
            let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            background.material = .popover
            background.state = .active
            background.wantsLayer = true
            background.layer?.cornerRadius = size.height < 60 ? 10 : 14
            background.layer?.masksToBounds = true
            host.frame = background.bounds
            background.addSubview(host)
            let x = min(max(anchor.midX - size.width / 2, bounds.minX), bounds.maxX - size.width)
            self.setFrame(NSRect(x: x.rounded(), y: top - size.height, width: size.width, height: size.height), display: false)
            self.contentView = background
            self.invalidateShadow()
            self.makeKeyAndOrderFront(nil)
        }
        if !trusted || error != nil { render(nil) }
        else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                if self?.isVisible == false { render(nil) }
            }
        }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismiss() }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self, weak window] event in
            if event.window !== self && event.window !== window { self?.dismiss() }
            return event
        }
        guard trusted, error == nil else { return }
        let ltr = Constant.isUsingLTRLanguage
        let layout = TrayLayout.shared
        let includePinned = layout.mode == .grid || layout.includePinned
        let excluded = layout.excluded
        let mirrors = layout.mirrors
        capture = Task.detached(priority: .userInitiated) {
            let items = TrayItems.read(separator: separator, permanent: permanent, ltr: ltr)
            guard !Task.isCancelled else { return }
            let visible = items.filter {
                !$0.permanent && !($0.hidden && excluded.contains($0.id)) &&
                (includePinned || ($0.hidden && !mirrors.contains($0.id)))
            }
            let fresh = await TrayItems.capture(visible)
            if !Task.isCancelled { await MainActor.run { render(fresh) } }
        }
    }
}
