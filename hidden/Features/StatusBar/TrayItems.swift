import AppKit
import ApplicationServices
import ScreenCaptureKit

struct TrayItem: Identifiable {
    let id: String
    let element: AXUIElement
    let pid: pid_t
    let position: CGPoint
    let name: String
    let windowID: CGWindowID
    let width: CGFloat
    var icon: NSImage?
    let hidden: Bool
    let permanent: Bool


    var tileWidth: CGFloat {
        if icon != nil { return min(180, max(26, (width * 0.91).rounded())) }
        let text = (caption as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
        return min(100, max(32, ceil(text.width + 15)))
    }

    var caption: String {
        switch name {
        case "Microsoft Defender Helper": return "Defender"
        case "Docker Desktop": return "Docker"
        case "TextInputMenuAgent": return "输入法"
        case "音频和视频控制": return "音视频"
        default: return name.hasSuffix(" Helper") ? String(name.dropLast(7)) : name
        }
    }

}

enum TrayItems {
    private struct Window {
        let pid: pid_t
        let id: CGWindowID
        let frame: CGRect
    }

    private static func candidates() -> [Window] {
        let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  info[kCGWindowLayer as String] as? Int32 == CGWindowLevelForKey(.statusWindow),
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.height > 0, frame.height <= 64, frame.width > 0, frame.width < 600 else { return nil }
            return Window(pid: pid, id: id, frame: frame)
        }
    }

    // The content filter targets just the status window. No desktop capture or files.
    static func capture(_ input: [TrayItem]) async -> [TrayItem] {
        guard !Task.isCancelled, !input.isEmpty, CGPreflightScreenCaptureAccess(),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        else { return input }
        let ids = Set(input.map(\.windowID))
        let windows = content.windows.filter { ids.contains($0.windowID) && $0.windowLayer == Int(CGWindowLevelForKey(.statusWindow)) }
        var entries = input
        await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            for window in windows {
                if Task.isCancelled { break }
                guard let item = input.first(where: { $0.windowID == window.windowID }),
                      window.owningApplication?.processID == item.pid,
                      window.frame.height <= 64, window.frame.width < 600 else { continue }
                group.addTask {
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int(window.frame.width * 2))
                    config.height = max(1, Int(window.frame.height * 2))
                    config.showsCursor = false
                    config.ignoreShadowsSingleWindow = true
                    let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (window.windowID, image)
                }
            }
            for await (id, image) in group {
                guard let image = image, let index = entries.firstIndex(where: { $0.windowID == id }) else { continue }
                let size = NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
                entries[index].icon = NSImage(cgImage: image, size: size)
            }
        }
        return entries
    }

    // Choose the opposite material for the menu bar's monochrome foreground.
    static func lightGlyphs(_ entries: [TrayItem]) -> Bool {
        var votes = 0
        for icon in entries.compactMap(\.icon).prefix(10) {
            guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let pixels = NSBitmapImageRep(cgImage: image)
            for x in stride(from: 0, to: pixels.pixelsWide, by: 5) {
                for y in stride(from: 0, to: pixels.pixelsHigh, by: 5) {
                    guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                          color.alphaComponent > 0.6 else { continue }
                    votes += color.brightnessComponent > 0.5 ? 1 : -1
                }
            }
        }
        return votes >= 0
    }

    private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(item, key as CFString, &result)
        return result
    }

    static func position(_ item: AXUIElement) -> CGPoint? {
        guard let raw = attribute(item, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    // AX and CG use top-left global coordinates. X is shared with AppKit, including negative values.
    static func read(separator: CGRect, permanent: CGRect?, ltr: Bool) -> [TrayItem] {
        var items = [TrayItem]()
        var occurrences = [String: Int]()
        for (pid, windows) in Dictionary(grouping: candidates(), by: \.pid).sorted(by: { $0.key < $1.key }) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            guard let bar = attribute(app, kAXExtrasMenuBarAttribute),
                  CFGetTypeID(bar) == AXUIElementGetTypeID(),
                  let children = attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
                  let process = NSRunningApplication(processIdentifier: pid) else { continue }
            for item in children {
                guard let p = position(item), attribute(item, kAXRoleAttribute) as? String == kAXMenuBarItemRole else { continue }
                let deep = permanent.map { ltr ? p.x < $0.midX : p.x > $0.midX } ?? false
                let identifier = attribute(item, kAXIdentifierAttribute) as? String ?? ""
                let system = identifier.hasPrefix("com.apple.menuextra.")
                let detail = system ? (attribute(item, kAXDescriptionAttribute) as? String)?
                    .components(separatedBy: CharacterSet(charactersIn: "、，,\n")).first : nil
                let name = detail ?? process.localizedName ?? "App"
                let matching = windows.filter { $0.frame.insetBy(dx: -2, dy: -1).contains(p) }
                guard let window = matching.min(by: {
                    abs($0.frame.minX - p.x) < abs($1.frame.minX - p.x)
                }) else { continue }
                let owner = process.bundleIdentifier ?? process.executableURL?.lastPathComponent ?? name
                let key = owner + "/" + identifier
                let index = occurrences[key, default: 0]
                occurrences[key] = index + 1
                items.append(TrayItem(id: key + "#\(index)", element: item, pid: pid, position: p, name: name, windowID: window.id, width: window.frame.width,
                                      hidden: ltr ? p.x < separator.midX : p.x > separator.midX, permanent: deep))
            }
        }
        return items.sorted { ltr ? $0.position.x < $1.position.x : $0.position.x > $1.position.x }
    }

    // Exclude the status icon itself and pre-existing windows of the same application.
    static func openWindows(of pid: pid_t, screen: CGRect) -> Set<CGWindowID> {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { info -> CGWindowID? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  info[kCGWindowLayer as String] as? Int32 != CGWindowLevelForKey(.statusWindow) || (bounds["Height"] ?? 0) > 40,
                  let y = bounds["Y"], y >= screen.minY, y < screen.minY + 100 else { return nil }
            return info[kCGWindowNumber as String] as? CGWindowID
        })
    }

    /// Wait for WindowServer to reflow the selected item before asking its owner to open a menu.
    static func press(_ item: TrayItem, screen: CGRect, waitForLayout: Bool) async -> AXError {
        AXUIElementSetMessagingTimeout(item.element, 0.5)
        if waitForLayout {
            var ready = false
            for _ in 0..<24 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if Task.isCancelled { return .failure }
                if let p = position(item.element), screen.contains(p) {
                    ready = true
                    break
                }
            }
            guard ready else { return .failure }
        }
        guard !Task.isCancelled else { return .failure }
        return AXUIElementPerformAction(item.element, kAXPressAction as CFString)
    }
}

/// One in-memory snapshot shared by the drawer, settings and menu bar.
/// Startup enumerates accessibility metadata only. Images are requested on demand.
@MainActor
final class TrayCatalog: ObservableObject {
    static let shared = TrayCatalog()
    @Published private(set) var items: [TrayItem] = []
    @Published private(set) var ready = false
    @Published private(set) var bright = true
    private var load: Task<Void, Never>?
    private var request = UUID()
    private var lastImageUpdate = Date.distantPast
    private var capturedNative = false
    var updated: (() -> Void)?

    enum Scope { case metadata, drawer, settings }

    func clearImages() {
        request = UUID()
        load?.cancel()
        load = nil
        lastImageUpdate = .distantPast
        items = items.map { entry in var copy = entry; copy.icon = nil; return copy }
        bright = false
        updated?()
    }

    func refresh(_ frames: (CGRect, CGRect?), scope: Scope, force: Bool = false) {
        if scope == .metadata && load != nil && !force { return }
        let layout = TrayLayout.shared
        let images = layout.useImages && scope != .metadata && CGPreflightScreenCaptureAccess()
        guard AXIsProcessTrusted() else {
            request = UUID()
            load?.cancel()
            load = nil
            items = []
            ready = true
            updated?()
            return
        }
        if !images && scope != .metadata && items.contains(where: { $0.icon != nil }) { clearImages() }
        let native = scope == .settings || layout.mode == .grid || layout.includePinned
        if !force && images && scope == .drawer && (!native || capturedNative) &&
            Date().timeIntervalSince(lastImageUpdate) < 2 { return }
        let generation = UUID()
        request = generation
        load?.cancel()
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let excluded = layout.excluded
        let ltr = Constant.isUsingLTRLanguage
        load = Task.detached(priority: .userInitiated) {
            var entries = TrayItems.read(separator: frames.0, permanent: frames.1, ltr: ltr)
            if Task.isCancelled { return }
            for index in entries.indices {
                let item = entries[index]
                if let previous = old[item.id], previous.windowID == item.windowID, previous.pid == item.pid {
                    entries[index].icon = previous.icon
                }
            }
            if images {
                let input = entries.filter {
                    scope == .settings || (!$0.permanent && ($0.hidden ? !excluded.contains($0.id) : native))
                }
                let snapshot = await TrayItems.capture(input)
                guard !Task.isCancelled else { return }
                let icons = Dictionary(snapshot.map { ($0.id, $0.icon) }, uniquingKeysWith: { first, _ in first })
                for index in entries.indices {
                    let item = entries[index]
                    if let icon = icons[item.id] ?? nil { entries[index].icon = icon }
                    else if scope == .drawer && (item.permanent || (item.hidden && excluded.contains(item.id))) {
                        entries[index].icon = nil
                    }
                }
            }
            await self.publish(entries, generation: generation, images: images, native: native)
        }
    }

    private func publish(_ entries: [TrayItem], generation: UUID, images: Bool, native: Bool) async {
        while request == generation && NSEvent.pressedMouseButtons != 0 {
            try? await Task.sleep(nanoseconds: 70_000_000)
        }
        guard request == generation, !Task.isCancelled else { return }
        load = nil
        capturedNative = images && native
        lastImageUpdate = images ? Date() : .distantPast
        bright = entries.contains(where: { $0.icon != nil }) && TrayItems.lightGlyphs(entries)
        items = entries
        ready = true
        updated?()
    }
}
