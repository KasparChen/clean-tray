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

    var tileWidth: CGFloat { min(200, max(26, (width * 0.92).rounded())) }

    var caption: String {
        switch name {
        case "Microsoft Defender Helper": return "Defender"
        case "Docker Desktop": return "Docker"
        case "TextInputMenuAgent": return L10n.tr("tray.item.input_source", fallback: "Input")
        case "音频和视频控制": return L10n.tr("tray.item.audio_video", fallback: "AV")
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

    static func windowWidths() -> [CGWindowID: CGFloat] {
        Dictionary(candidates().map { ($0.id, $0.frame.width) }, uniquingKeysWith: max)
    }

    // A sleeping display can leave a ScreenCaptureKit callback pending indefinitely.
    // Finishing the stream unblocks the caller even when the framework ignores cancellation.
    static func bounded<Value>(seconds: Double = 1.2,
                               start: (@escaping (Value?) -> Void) -> Void) async -> Value? {
        let (stream, continuation) = AsyncStream<Value>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let timeout = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { continuation.finish() }
        }
        defer { timeout.cancel(); continuation.finish() }
        start { value in
            if let value = value { continuation.yield(value) }
            continuation.finish()
        }
        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }

    static var sessionActive: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["kCGSSessionOnConsoleKey"] as? Bool == true &&
            session["CGSSessionScreenIsLocked"] as? Bool != true &&
            CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }

    enum CaptureFailure: Error {
        case denied, unavailable
        static func classify(_ error: Error?) -> CaptureFailure? {
            guard let error = error as NSError?, error.domain == SCStreamErrorDomain else { return nil }
            switch error.code {
            case SCStreamError.Code.userDeclined.rawValue, SCStreamError.Code.missingEntitlements.rawValue,
                 SCStreamError.Code.userStopped.rawValue: return .denied
            default: return nil
            }
        }
    }

    // Require corroborating WindowServer metadata before the first SCK call. Do not
    // read or keep the titles themselves. Preflight alone can be stale after a revoke.
    private static func canReadWindows() -> Bool {
        guard sessionActive, AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(),
              let info = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return info.contains {
            guard let owner = $0[kCGWindowOwnerPID as String] as? pid_t,
                  owner != getpid(), owner > 0, let layer = $0[kCGWindowLayer as String] as? Int32,
                  layer == 0 || layer == CGWindowLevelForKey(.statusWindow) else { return false }
            return $0[kCGWindowName as String] != nil
        }
    }

    // Only one outstanding request. A rejected or stalled call stops the batch.
    static func capture(_ input: [TrayItem]) async throws -> [CGWindowID: NSImage] {
        guard !input.isEmpty else { return [:] }
        try Task.checkCancellation()
        guard canReadWindows() else { throw CaptureFailure.unavailable }
        let response: Result<SCShareableContent, CaptureFailure>? = await bounded { done in
            SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { content, error in
                if let content = content, error == nil { done(.success(content)) }
                else { done(.failure(CaptureFailure.classify(error) ?? .unavailable)) }
            }
        }
        guard let response = response else { throw CaptureFailure.unavailable }
        let content = try response.get()
        var result = [CGWindowID: NSImage]()
        for item in input {
            try Task.checkCancellation()
            guard let window = content.windows.first(where: { $0.windowID == item.windowID }),
                  window.windowLayer == Int(CGWindowLevelForKey(.statusWindow)),
                  window.owningApplication?.processID == item.pid,
                  window.frame.height > 0, window.frame.height <= 64,
                  window.frame.width > 0, window.frame.width < 600 else { continue }
            guard sessionActive, AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else { throw CaptureFailure.unavailable }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            config.width = max(1, Int(window.frame.width * 2))
            config.height = max(1, Int(window.frame.height * 2))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let shot: Result<CGImage?, CaptureFailure>? = await bounded { done in
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                    if let error = error { done(.failure(CaptureFailure.classify(error) ?? .unavailable)) }
                    else { done(.success(image)) }
                }
            }
            guard let shot = shot else { throw CaptureFailure.unavailable }
            guard let image = try shot.get(), hasPixels(image) else { continue }
            let size = NSSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
            result[item.windowID] = NSImage(cgImage: image, size: size)
        }
        return result
    }

    // Offscreen windows can return a fully transparent buffer during a reflow.
    static func hasPixels(_ image: CGImage) -> Bool {
        var mask = [UInt8](repeating: 0, count: image.width * image.height * 4)
        return mask.withUnsafeMutableBytes { data in
            guard let context = CGContext(data: data.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return stride(from: 3, to: data.count, by: 4).contains { data[$0] > 24 }
        }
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
        var matched = Set<CGWindowID>()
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
                let owner = process.bundleIdentifier ?? process.executableURL?.lastPathComponent ?? name
                let key = owner + "/" + identifier
                let index = occurrences[key, default: 0]
                occurrences[key] = index + 1
                let matching = windows.filter {
                    !matched.contains($0.id) && $0.frame.insetBy(dx: -2, dy: -1).contains(p) &&
                    abs($0.frame.minX - p.x) <= 16
                }
                guard let window = matching.min(by: {
                    abs($0.frame.minX - p.x) < abs($1.frame.minX - p.x)
                }) else { continue }
                matched.insert(window.id)
                items.append(TrayItem(id: key + "#\(index)", element: item, pid: pid, position: p, name: name, windowID: window.id, width: window.frame.width,
                                      hidden: ltr ? p.x < separator.midX : p.x > separator.midX, permanent: deep))
            }
        }
        return items.sorted { ltr ? $0.position.x < $1.position.x : $0.position.x > $1.position.x }
    }

    static func reconcile(_ items: inout [TrayItem], previous: [TrayItem], ltr: Bool) {
        let live = candidates()
        for old in previous {
            guard !items.contains(where: { $0.windowID == old.windowID || $0.id == old.id }),
                  let window = live.first(where: { $0.id == old.windowID && $0.pid == old.pid }),
                  window.frame.width == old.width else { continue }
            items.append(TrayItem(id: old.id, element: old.element, pid: old.pid, position: window.frame.origin,
                                  name: old.name, windowID: old.windowID, width: old.width, icon: old.icon,
                                  hidden: old.hidden, permanent: old.permanent))
        }
        items.sort { ltr ? $0.position.x < $1.position.x : $0.position.x > $1.position.x }
    }

    static func menuIsVisible(_ frame: CGRect, on screen: CGRect) -> Bool {
        guard frame.width > 1, frame.height > 1, frame.minY >= screen.minY - 1,
              frame.minY < screen.minY + 100 else { return false }
        // Allow a shadow to overhang, never count a menu on a different screen.
        return screen.insetBy(dx: -8, dy: -8).contains(frame)
    }

    // Exclude status icons and pre-existing windows of the same application.
    static func openWindows(of pid: pid_t, screen: CGRect) -> Set<CGWindowID> {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(windows.compactMap { info -> CGWindowID? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  info[kCGWindowLayer as String] as? Int32 != CGWindowLevelForKey(.statusWindow) || (bounds["Height"] ?? 0) > 40,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), menuIsVisible(frame, on: screen) else { return nil }
            return info[kCGWindowNumber as String] as? CGWindowID
        })
    }

    /// Wait for WindowServer to reflow the selected item before asking its owner to open a menu.
    static func press(_ item: TrayItem, screen: CGRect, waitForLayout: Bool) async -> AXError {
        AXUIElementSetMessagingTimeout(item.element, 0.5)
        guard sessionActive else { return .failure }
        if waitForLayout {
            var ready = false
            for _ in 0..<24 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if Task.isCancelled || !sessionActive { return .failure }
                if let p = position(item.element), screen.contains(p) {
                    ready = true
                    break
                }
            }
            guard ready else { return .failure }
        }
        guard !Task.isCancelled else { return .failure }
        // A cached tile must never press a replacement window after its owner restarts.
        guard sessionActive, AXIsProcessTrusted(), let point = position(item.element),
              let owner = candidates().first(where: { $0.pid == item.pid && $0.id == item.windowID }),
              screen.contains(owner.frame), owner.frame.insetBy(dx: -2, dy: -1).contains(point),
              abs(owner.frame.minX - point.x) <= 16 else { return .failure }
        // Use the verified AX element, never a coordinate click. The real status
        // window can be behind the notch even though its menu fits below it.
        guard !Task.isCancelled, sessionActive else { return .failure }
        return AXUIElementPerformAction(item.element, kAXPressAction as CFString)
    }
}

/// One in-memory snapshot shared by the drawer, settings and menu bar.
/// Warm the initial drawer once. Reopen from memory and refresh on demand.
@MainActor
final class TrayCatalog: ObservableObject {
    static let shared = TrayCatalog()
    @Published private(set) var items: [TrayItem] = []
    @Published private(set) var ready = false
    @Published private(set) var bright = true
    private var load: Task<Void, Never>?
    var isLoading: Bool { load != nil }
    private var request = UUID()
    private var lastImageUpdate = Date.distantPast
    private var capturedNative = false
    private var loadingScope: Scope?
    private var loadingNative = false
    private var pending: ((CGRect, CGRect?), Scope)?
    private var stopped = false
    private var unresponsive = Set<CGWindowID>()
    @Published private(set) var issue: String?
    @Published private(set) var missed = 0
    var updated: (() -> Void)?

    enum Scope { case metadata, pins, drawer, settings }

    private var menuTracking = false

    func setMenuTracking(_ active: Bool) {
        menuTracking = active
        if active { cancelRefresh() }
    }

    private func cancelRefresh() {
        request = UUID()
        pending = nil
        load?.cancel()
        load = nil
        loadingScope = nil
        lastImageUpdate = .distantPast
    }

    private func invalidate(_ reason: String) {
        cancelRefresh()
        items = []
        bright = false
        missed = 0
        unresponsive.removeAll()
        issue = reason
        ready = true
        updated?()
    }

    static var lockedIssue: String {
        L10n.tr("tray.issue.locked", fallback: "Please reopen after unlocking your Mac.")
    }

    static var accessIssue: String? {
        guard TrayLayout.shared.useImages else {
            return L10n.tr("tray.issue.images_disabled", fallback: "Tray icon capture is turned off.")
        }
        guard TrayItems.sessionActive else { return lockedIssue }
        guard AXIsProcessTrusted() else {
            return L10n.tr("tray.issue.missing_ax", fallback: "Please enable Accessibility and Screen Recording for Clean Tray in System Settings → Privacy & Security, then relaunch.")
        }
        guard CGPreflightScreenCaptureAccess() else {
            return L10n.tr("tray.issue.missing_screen", fallback: "This build cannot capture tray icons. The existing Screen Recording grant may belong to a different build.")
        }
        return nil
    }

    @discardableResult
    func checkAccess() -> Bool {
        guard !stopped else { return false }
        if let problem = Self.accessIssue {
            invalidate(problem)
            return false
        }
        return true
    }

    func refresh(_ frames: (CGRect, CGRect?), scope: Scope, force: Bool = false, automatic: Bool = false) {
        guard !menuTracking, !automatic || (issue == nil && load == nil), checkAccess() else { return }
        let layout = TrayLayout.shared
        let native = scope == .settings
        if load != nil {
            if scope == .metadata || scope == .pins { return }
            if !force && (loadingScope == .settings || (loadingScope == scope && (!native || loadingNative))) { return }
            pending = (frames, pending?.1 == .settings ? .settings : scope)
            return
        }
        if !force {
            if scope == .drawer && (!native || capturedNative) &&
                Date().timeIntervalSince(lastImageUpdate) < 2 { return }
        }
        if issue != nil { issue = nil; ready = false }
        let generation = UUID()
        request = generation
        load?.cancel()
        loadingScope = scope
        loadingNative = native
        let old = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let excluded = layout.excluded
        let pins = layout.mirrors
        let visiblePins = layout.displayedPins
        let skip = automatic ? unresponsive : []
        let ltr = Constant.isUsingLTRLanguage
        load = Task.detached(priority: .userInitiated) {
            var entries = TrayItems.read(separator: frames.0, permanent: frames.1, ltr: ltr)
            guard !Task.isCancelled else { return }
            // AX and WindowServer can briefly disagree while the divider is moving.
            // Reconcile metadata once, before requesting any images. Only carry a
            // previously verified entry across the same live owner and window.
            let found = Set(entries.map(\.windowID))
            let missingItems = old.values.filter { !found.contains($0.windowID) && $0.icon != nil }
            if !missingItems.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, TrayItems.sessionActive, AXIsProcessTrusted() else {
                    if !Task.isCancelled { await self.captureStopped(generation, denied: false) }
                    return
                }
                let first = entries
                entries = TrayItems.read(separator: frames.0, permanent: frames.1, ltr: ltr)
                TrayItems.reconcile(&entries, previous: first + Array(missingItems), ltr: ltr)
            }
            for index in entries.indices {
                let item = entries[index]
                if let previous = old[item.id], previous.windowID == item.windowID,
                   previous.pid == item.pid, previous.width == item.width {
                    entries[index].icon = previous.icon
                }
            }
            let requested = entries.filter { item in
                switch scope {
                case .metadata: return false
                case .settings: return !automatic || item.icon == nil
                case .pins: return item.hidden && !item.permanent && pins.contains(item.id) && !excluded.contains(item.id) && (item.icon == nil || visiblePins.contains(item.id))
                case .drawer: return !item.permanent && !excluded.contains(item.id) && (item.hidden || native)
                }
            }
            let input = requested.filter { !skip.contains($0.windowID) }
            let icons: [CGWindowID: NSImage]
            do {
                icons = try await TrayItems.capture(input)
            } catch {
                guard !Task.isCancelled else { return }
                await self.captureStopped(generation, denied: error as? TrayItems.CaptureFailure == .denied)
                return
            }
            guard !Task.isCancelled else { return }
            for index in entries.indices {
                if let icon = icons[entries[index].windowID] { entries[index].icon = icon }
            }
            let missing = Set(requested.map(\.windowID)).subtracting(icons.keys)
            await self.publish(entries, generation: generation, native: native, missing: missing)
        }
    }

    private func captureStopped(_ generation: UUID, denied: Bool) {
        guard generation == request else { return }
        stopped = denied
        invalidate(denied
                   ? L10n.tr("tray.issue.capture_denied", fallback: "Screen Recording access was revoked. Confirm permissions in System Settings and relaunch Clean Tray.")
                   : L10n.tr("tray.issue.capture_unavailable", fallback: "Unable to read icons; refresh paused. Reopen the drawer to retry."))
    }

    private func publish(_ entries: [TrayItem], generation: UUID, native: Bool, missing: Set<CGWindowID>) async {
        while request == generation && NSEvent.pressedMouseButtons != 0 {
            try? await Task.sleep(nanoseconds: 70_000_000)
        }
        guard request == generation, !Task.isCancelled, checkAccess() else { return }
        let full = loadingScope == .drawer || loadingScope == .settings
        load = nil
        loadingScope = nil
        if entries.isEmpty {
            invalidate(L10n.tr("tray.issue.menubar_empty", fallback: "Temporarily unable to read the menu bar. Please reopen."))
            return
        }
        if full {
            capturedNative = native
            lastImageUpdate = missing.isEmpty ? Date() : .distantPast
            let managed = entries.filter { $0.hidden && !$0.permanent && !TrayLayout.shared.excluded.contains($0.id) }
            if !managed.isEmpty && managed.allSatisfy({ missing.contains($0.windowID) }) {
                invalidate(L10n.tr("tray.issue.fallback_native", fallback: "Temporarily unable to read icons. Expanded the native menu bar instead."))
                return
            }
            unresponsive = missing
        } else {
            unresponsive.formUnion(missing)
        }
        missed = unresponsive.count
        bright = entries.contains(where: { $0.icon != nil }) && TrayItems.lightGlyphs(entries)
        items = entries
        ready = true
        let next = pending
        pending = nil
        updated?()
        if let (frames, scope) = next { refresh(frames, scope: scope, force: true) }
    }
}
