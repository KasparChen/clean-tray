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
            Text(item.caption).lineLimit(1).font(.system(size: 12, weight: .medium))
                .truncationMode(.tail).padding(.horizontal, 4)
        }
    }
}

private struct TrayView: View {
    let items: [TrayItem]
    let trusted: Bool
    let error: String?
    let heightLimit: CGFloat
    let widthLimit: CGFloat
    let select: (TrayItem) -> Void
    let settings: () -> Void
    let authorize: () -> Void
    @ObservedObject private var layout = TrayLayout.shared

    private var compact: Bool { layout.mode == .compact }

    private func tiles(_ shown: [TrayItem]) -> some View {
        ForEach(shown) { item in
            VStack(spacing: 0) {
                StatusGlyph(item: item).frame(width: compact ? item.tileWidth : 74, height: 34)
                if !compact && item.icon != nil {
                    Text(item.caption).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(width: compact ? item.tileWidth : 78, height: compact ? 34 : 60)
            .overlay(TrayTarget(item: item, press: { select(item) }, drop: { source in
                layout.move(source.id, to: item.id, visible: shown.map(\.id))
            }))
        }
    }

    private var gear: some View {
        Button(action: settings) {
            Image(systemName: "gearshape").font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false).help("设置").accessibilityLabel("设置")
    }

    var body: some View {
        let shown = layout.sorted(items.filter { !$0.permanent && layout.visible(id: $0.id, behindDivider: $0.hidden) })
        if !trusted || error != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Clean Tray").font(.headline); Spacer(); gear }
                Text(error ?? "请允许 Clean Tray 通过辅助功能读取和点击菜单栏图标。")
                    .fixedSize(horizontal: false, vertical: true)
                if !trusted { Button("打开辅助功能设置", action: authorize) }
            }.padding(14).frame(width: 336)
        } else if shown.isEmpty {
            HStack(spacing: 8) {
                Text("收纳区为空").font(.callout).foregroundStyle(.secondary)
                gear
            }.padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 4)
        } else if compact {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) { tiles(shown) }
                }.frame(width: min(widthLimit - 48, ceil(shown.reduce(0) { $0 + $1.tileWidth })), height: 34)
                gear
            }.padding(.horizontal, 6).padding(.vertical, 2)
        } else {
            VStack(spacing: 0) {
                HStack {
                    Text("Clean Tray").font(.headline)
                    Spacer()
                    gear
                }.padding(.leading, 16).padding(.trailing, 8).padding(.top, 6)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 2), count: 5), spacing: 2) {
                        tiles(shown)
                    }.padding(.bottom, 10)
                }.frame(height: min(CGFloat(((shown.count + 4) / 5) * 62 + 10), heightLimit))
            }.frame(width: 418)
        }
    }
}

final class TrayPanel: NSPanel {
    private var outsideMonitor: Any?
    private var localMonitor: Any?
    private weak var anchorButton: NSStatusBarButton?
    private var error: String?
    var onSelect: ((TrayItem) -> Void)?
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

    static func authorize(screen: Bool = false) {
        let pane: String
        if screen {
            _ = CGRequestScreenCaptureAccess()
            pane = "ScreenCapture"
        } else {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            pane = "Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    func dismiss() {
        if let monitor = outsideMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localMonitor { NSEvent.removeMonitor(monitor) }
        outsideMonitor = nil
        localMonitor = nil
        anchorButton = nil
        orderOut(nil)
        contentView = nil
        onClose?()
    }

    func show(from button: NSStatusBarButton, error: String? = nil) {
        guard let window = button.window else { return }
        if isOpening { dismiss() }
        self.error = error
        anchorButton = button
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.dismiss() }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self, weak window] event in
            if event.window !== self && event.window !== window { self?.dismiss() }
            return event
        }
        redraw()
    }

    func redraw() {
        guard let window = anchorButton?.window, let screen = window.screen ?? NSScreen.main else { return }
        let anchor = window.frame
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 0)
        let top = min(anchor.minY, bounds.maxY) - 5
        let catalog = TrayCatalog.shared
        let trusted = AXIsProcessTrusted()
        if trusted && !catalog.ready && error == nil { return }
        let view = TrayView(items: catalog.items, trusted: trusted, error: error,
            heightLimit: top - bounds.minY - 50, widthLimit: bounds.width,
            select: { [weak self] item in self?.dismiss(); self?.onSelect?(item) },
            settings: { [weak self] in self?.dismiss(); Util.showPrefWindow() },
            authorize: { [weak self] in self?.dismiss(); TrayPanel.authorize() })
        let dark = catalog.bright
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view)
        host.focusRingType = .none
        let size = host.fittingSize
        let surface = NSView(frame: NSRect(origin: .zero, size: size))
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor(white: dark ? 0.16 : 0.975, alpha: 0.97).cgColor
        surface.layer?.cornerRadius = size.height < 60 ? 10 : 14
        surface.layer?.masksToBounds = true
        host.frame = surface.bounds
        surface.addSubview(host)
        let center = Constant.isUsingLTRLanguage ? anchor.maxX - 16 : anchor.minX + 16
        let x = min(max(center - size.width / 2, bounds.minX), bounds.maxX - size.width)
        setFrame(NSRect(x: x.rounded(), y: top - size.height, width: size.width, height: size.height), display: false)
        contentView = surface
        invalidateShadow()
        if !isVisible { makeKeyAndOrderFront(nil) }
    }
}
