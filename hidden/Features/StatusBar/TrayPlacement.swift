import AppKit

/// Only invoked by an explicit change in Settings. Never moves items during enumeration, launch or panel sorting.
enum TrayPlacement {
    @MainActor static func move(_ item: TrayItem, divider: NSStatusItem, pinned: Bool) async -> Bool {
        guard TrayItems.sessionActive, !Task.isCancelled, AXIsProcessTrusted(), let window = divider.button?.window,
              let display = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let start = TrayItems.position(item.element) else { return false }
        let bounds = CGDisplayBounds(display)
        var sizeValue: CFTypeRef?
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(item.element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let value = sizeValue, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgSize, &size) else { return false }
        let source = CGPoint(x: start.x + size.width / 2, y: start.y + size.height / 2)
        let right = pinned == Constant.isUsingLTRLanguage
        let destination = CGPoint(x: right ? window.frame.maxX + item.width / 2 : window.frame.minX - item.width / 2, y: source.y)
        // If a notch, a menu or an overlapping app owns this point, do not send a drag.
        var hit: AXUIElement?
        guard bounds.contains(source), bounds.contains(destination),
              abs(source.y - bounds.minY) <= 40,
              abs(source.x - window.frame.midX) < bounds.width,
              (source.x > window.frame.midX) != right,
              AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(source.x), Float(source.y), &hit) == .success,
              let target = hit, CFEqual(target, item.element),
              NSEvent.pressedMouseButtons == 0 else { return false }

        let original = CGEvent(source: nil)?.location
        let steps = 12
        var events = [CGEvent]()
        for index in 0...steps + 1 {
            let type: CGEventType = index == 0 ? .leftMouseDown : (index > steps ? .leftMouseUp : .leftMouseDragged)
            let x = source.x + (destination.x - source.x) * CGFloat(min(index, steps)) / CGFloat(steps)
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                      mouseCursorPosition: CGPoint(x: x, y: source.y), mouseButton: .left) else { return false }
            event.flags = .maskCommand
            events.append(event)
        }
        guard TrayItems.sessionActive, !Task.isCancelled, NSEvent.pressedMouseButtons == 0 else { return false }
        for event in events {
            if Task.isCancelled || !TrayItems.sessionActive {
                // Balance our own mouse-down only while the same session is active.
                if event !== events.first, TrayItems.sessionActive { events.last?.post(tap: .cghidEventTap) }
                return false
            }
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(nanoseconds: 18_000_000)
        }
        if TrayItems.sessionActive, let point = original { CGWarpMouseCursorPosition(point) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard let final = TrayItems.position(item.element) else { return false }
        return (final.x > window.frame.midX) == right
    }
}
