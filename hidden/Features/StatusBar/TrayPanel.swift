import AppKit
import SwiftUI

// A private, in-process drag. Nothing identifying the status item is put on a public pasteboard.
struct TrayTarget: NSViewRepresentable {
    var item: TrayItem?
    var isDraggable: Bool = true
    var press: () -> Void
    var drop: (TrayItem, Bool) -> Void
    var onDragStateChange: ((Bool) -> Void)? = nil
    var onDropHighlightChange: ((Bool) -> Void)? = nil
    var contextMenu: (() -> NSMenu?)? = nil

    func makeNSView(context: Context) -> Target { Target(frame: .zero) }
    func updateNSView(_ view: Target, context: Context) {
        view.item = item
        view.isDraggable = isDraggable
        view.press = press
        view.drop = drop
        view.onDragStateChange = onDragStateChange
        view.onDropHighlightChange = onDropHighlightChange
        view.contextMenuProvider = contextMenu
        view.toolTip = item?.name
        view.setAccessibilityLabel(item?.name)
        view.setAccessibilityElement(item != nil)
        view.window?.invalidateCursorRects(for: view)
    }

    final class Target: NSView, NSDraggingSource {
        private static let type = NSPasteboard.PasteboardType("io.github.KasparChen.CleanTray.local")
        private static let crimson = NSColor(srgbRed: 0.714, green: 0.247, blue: 0.275, alpha: 1)

        var item: TrayItem?
        var isDraggable: Bool = true
        var press: (() -> Void)?
        var drop: ((TrayItem, Bool) -> Void)?
        var onDragStateChange: ((Bool) -> Void)?
        var onDropHighlightChange: ((Bool) -> Void)?
        var contextMenuProvider: (() -> NSMenu?)?

        private var originalItem: TrayItem?
        private var origin: NSPoint?
        private var tracking: NSTrackingArea?
        private let indicatorLayer = CALayer()
        private var dropAfter = true
        private var isHoveringDrop = false

        override var mouseDownCanMoveWindow: Bool { false }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 6
            indicatorLayer.backgroundColor = Self.crimson.cgColor
            indicatorLayer.cornerRadius = 1.25
            indicatorLayer.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
            indicatorLayer.borderWidth = 0.5
            indicatorLayer.isHidden = true
            layer?.addSublayer(indicatorLayer)
            registerForDraggedTypes([Self.type])
            setAccessibilityRole(.button)
        }
        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func accessibilityPerformPress() -> Bool { press?(); return true }
        override func menu(for event: NSEvent) -> NSMenu? { contextMenuProvider?() }

        override func resetCursorRects() {
            super.resetCursorRects()
            if item != nil && isDraggable {
                addCursorRect(bounds, cursor: .openHand)
            }
        }

        override func updateTrackingAreas() {
            if let old = tracking { removeTrackingArea(old) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) {
            guard item != nil else { return }
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
        }

        override func mouseExited(with event: NSEvent) {
            layer?.backgroundColor = nil
        }

        override func mouseDown(with event: NSEvent) {
            originalItem = item
            origin = event.locationInWindow
        }

        override func mouseUp(with event: NSEvent) {
            defer { origin = nil }
            if origin != nil && originalItem?.id == item?.id && bounds.contains(convert(event.locationInWindow, from: nil)) {
                press?()
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard isDraggable, let start = origin, let item = originalItem, item.id == self.item?.id,
                  hypot(start.x - event.locationInWindow.x, start.y - event.locationInWindow.y) > 3 else { return }
            origin = nil
            layer?.backgroundColor = nil
            let data = NSPasteboardItem()
            data.setString("move", forType: Self.type)
            let drag = NSDraggingItem(pasteboardWriter: data)
            guard let image = item.icon else { return }
            let size = NSSize(width: min(max(22, bounds.width - 8), image.size.width), height: min(28, bounds.height - 6))
            drag.setDraggingFrame(NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                                         width: size.width, height: size.height), contents: image)
            beginDraggingSession(with: [drag], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
            onDragStateChange?(true)
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            onDragStateChange?(false)
        }

        private func updateDropIndicator(for sender: NSDraggingInfo) {
            if item != nil {
                let local = convert(sender.draggingLocation, from: nil)
                let after = local.x >= bounds.midX
                dropAfter = after
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let x: CGFloat = after ? max(0, bounds.width - 2.5) : 0
                indicatorLayer.frame = CGRect(x: x, y: 4, width: 2.5, height: max(12, bounds.height - 8))
                indicatorLayer.isHidden = false
                CATransaction.commit()
                layer?.backgroundColor = Self.crimson.withAlphaComponent(0.08).cgColor
            } else {
                dropAfter = true
                indicatorLayer.isHidden = true
                layer?.backgroundColor = Self.crimson.withAlphaComponent(0.07).cgColor
            }
        }

        private func setHoveringDrop(_ active: Bool) {
            guard isHoveringDrop != active else { return }
            isHoveringDrop = active
            onDropHighlightChange?(active)
        }

        private func clearDropIndicator() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            indicatorLayer.isHidden = true
            CATransaction.commit()
            layer?.backgroundColor = nil
            setHoveringDrop(false)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let source = sender.draggingSource as? Target, source !== self, source.window === window else { return [] }
            setHoveringDrop(true)
            updateDropIndicator(for: sender)
            return .move
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard let source = sender.draggingSource as? Target, source !== self, source.window === window else { return [] }
            updateDropIndicator(for: sender)
            return .move
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            clearDropIndicator()
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            clearDropIndicator()
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let insertAfter = dropAfter
            clearDropIndicator()
            guard let source = sender.draggingSource as? Target, source.window === window,
                  let draggedItem = source.originalItem else { return false }
            drop?(draggedItem, insertAfter)
            return true
        }
    }
}

struct StatusGlyph: View {
    let item: TrayItem
    var body: some View {
        if let icon = item.icon {
            Image(nsImage: icon).resizable().scaledToFit().accessibilityHidden(true)
        }
    }
}

private struct TrayView: View {
    let items: [TrayItem]
    let error: String?
    let heightLimit: CGFloat
    let widthLimit: CGFloat
    let select: (TrayItem) -> Void
    let settings: () -> Void
    let missing: Int
    @ObservedObject private var layout = TrayLayout.shared

    private var compact: Bool { layout.mode == .compact }

    private func tiles(_ shown: [TrayItem]) -> some View {
        ForEach(shown) { item in
            StatusGlyph(item: item)
                .frame(width: compact ? item.tileWidth : 74, height: 34)
                .frame(width: compact ? item.tileWidth : 78, height: compact ? 34 : 44)
                .overlay(TrayTarget(item: item, press: { select(item) }, drop: { source, after in
                    layout.move(source.id, to: item.id, after: after, visible: shown.map(\.id))
                }))
        }
    }

    private var gear: some View {
        Button(action: settings) {
            Image(systemName: "gearshape").overlay(alignment: .topTrailing) {
                if missing > 0 { Circle().fill(.orange).frame(width: 5, height: 5) }
            }.font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .help(L10n.tr("tray.panel.settings", fallback: "Settings"))
        .accessibilityLabel(L10n.tr("tray.panel.settings", fallback: "Settings"))
    }

    var body: some View {
        let eligible = items.filter { !$0.permanent && layout.visible(id: $0.id, behindDivider: $0.hidden) }
        let shown = layout.sorted(eligible.filter { $0.icon != nil })
        if let error = error {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Clean Tray").font(.headline); Spacer(); gear }
                Text(error)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(14).frame(width: 336)
        } else if shown.isEmpty {
            HStack(spacing: 8) {
                Text(eligible.isEmpty
                     ? L10n.tr("tray.panel.empty", fallback: "Drawer is empty")
                     : L10n.tr("tray.panel.unreadable", fallback: "Unable to read icons")).font(.callout).foregroundStyle(.secondary)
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
            HStack(alignment: .top, spacing: 6) {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(78), spacing: 2), count: 5), spacing: 2) {
                        tiles(shown)
                    }
                }.frame(width: 398, height: min(CGFloat(((shown.count + 4) / 5) * 46 - 2), heightLimit))
                gear.padding(.top, 7)
            }.padding(6)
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
        setAccessibilityElement(true)
        setAccessibilityRole(.window)
        setAccessibilityTitle("Clean Tray")
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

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
        if !catalog.ready && error == nil { return }
        let view = TrayView(items: catalog.items, error: error ?? catalog.issue,
            heightLimit: top - bounds.minY - 50, widthLimit: bounds.width,
            select: { [weak self] item in self?.dismiss(); self?.onSelect?(item) },
            settings: { [weak self] in self?.dismiss(); Util.showPrefWindow() },
            missing: catalog.missed)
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
