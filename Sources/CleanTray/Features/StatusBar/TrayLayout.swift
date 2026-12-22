import Foundation
import CoreGraphics

enum TrayMode: String, CaseIterable { case compact, grid }
enum Placement: String, CaseIterable { case pinned, drawer, excluded }

/// Stable identifiers keep order and exclusions independent of process IDs and runtime coordinates.
final class TrayLayout: ObservableObject {
    static let shared = TrayLayout()
    private let defaults: UserDefaults
    var changed: (() -> Void)?
    @Published var displayedPins = Set<String>()
    @Published var useImages: Bool {
        didSet { defaults.set(useImages, forKey: "tray.useImages"); changed?() }
    }
    // A system indicator can move across our arrow when the status item grows.
    // Its width must be charged on either side, exactly once.
    static func availableEdge(arrow: CGRect, neighbours: [CGRect], ltr: Bool) -> CGFloat {
        let edge = ltr ? arrow.maxX : -arrow.minX
        let occupied = neighbours.reduce(CGFloat(0)) { width, frame in
            let before = ltr ? frame.maxX <= arrow.minX + 1 : frame.minX >= arrow.maxX - 1
            return before ? width + frame.width : width
        }
        return edge - occupied
    }

    // The right edge belongs to the arrow. AppKit can hide the whole item up to 20pt inside the reported safe area.
    static func pinBudget(edge: CGFloat, safeEdge: CGFloat) -> CGFloat {
        max(0, floor(edge - safeEdge) - 32 - 24)
    }

    // The independent pin window has 8pt of AppKit padding on each side.
    static func groupBudget(edge: CGFloat, safeEdge: CGFloat) -> CGFloat {
        max(0, pinBudget(edge: edge, safeEdge: safeEdge) - 16)
    }

    static func fit(_ widths: [CGFloat], budget: CGFloat) -> Int {
        var space = budget
        for (index, width) in widths.enumerated() {
            if width > space { return index }
            space -= width
        }
        return widths.count
    }

    @Published var mode: TrayMode { didSet { defaults.set(mode.rawValue, forKey: "tray.mode") } }
    @Published var includePinned: Bool { didSet { defaults.set(includePinned, forKey: "tray.includePinned") } }
    @Published private(set) var mirrors: Set<String> {
        didSet { defaults.set(mirrors.sorted(), forKey: "tray.pins") }
    }
    @Published private(set) var excluded: Set<String> {
        didSet { defaults.set(excluded.sorted(), forKey: "tray.excluded") }
    }
    @Published private(set) var order: [String] {
        didSet { defaults.set(order, forKey: "tray.order"); changed?() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        useImages = defaults.object(forKey: "tray.useImages") == nil || defaults.bool(forKey: "tray.useImages")
        mode = TrayMode(rawValue: defaults.string(forKey: "tray.mode") ?? "") ?? .compact
        includePinned = defaults.bool(forKey: "tray.includePinned")
        mirrors = Set(defaults.stringArray(forKey: "tray.pins") ?? [])
        excluded = Set(defaults.stringArray(forKey: "tray.excluded") ?? [])
        order = defaults.stringArray(forKey: "tray.order") ?? []
    }

    func placement(id: String, behindDivider: Bool) -> Placement {
        if excluded.contains(id) { return .excluded }
        if !behindDivider || mirrors.contains(id) { return .pinned }
        return .drawer
    }

    func setMirrored(_ id: String, _ enabled: Bool) {
        if enabled { mirrors.insert(id); excluded.remove(id) } else { mirrors.remove(id) }
    }

    func setExcluded(_ id: String, _ hidden: Bool) {
        if hidden { excluded.insert(id); mirrors.remove(id) } else { excluded.remove(id) }
    }

    func visible(id: String, behindDivider: Bool) -> Bool {
        guard behindDivider else { return false }
        let zone = placement(id: id, behindDivider: true)
        guard zone != .excluded else { return false }
        if zone == .drawer { return true }
        let overflow = mirrors.contains(id) && !displayedPins.contains(id)
        return includePinned || overflow
    }

    func sorted<T: Identifiable>(_ items: [T]) -> [T] where T.ID == String {
        let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return items.sorted { ranks[$0.id, default: Int.max] < ranks[$1.id, default: Int.max] }
    }

    // Keep slots for items currently offline or filtered out. Both views share one sequence.
    func move(_ id: String, to target: String, visible: [String]) {
        guard id != target, let from = visible.firstIndex(of: id), let to = visible.firstIndex(of: target) else { return }
        var reordered = visible
        reordered.insert(reordered.remove(at: from), at: to)
        commitOrder(reordered, slots: visible)
    }

    func move(_ id: String, to target: String, after: Bool, visible: [String]) {
        guard id != target, let from = visible.firstIndex(of: id), let targetIndex = visible.firstIndex(of: target) else { return }
        var reordered = visible
        let moved = reordered.remove(at: from)
        let adjustedTarget = from < targetIndex ? targetIndex - 1 : targetIndex
        let destination = min(max(0, after ? adjustedTarget + 1 : adjustedTarget), reordered.count)
        reordered.insert(moved, at: destination)
        commitOrder(reordered, slots: visible)
    }

    private func commitOrder(_ reordered: [String], slots visible: [String]) {
        var next = order
        for key in visible where !next.contains(key) { next.append(key) }
        let slotSet = Set(visible)
        var iterator = reordered.makeIterator()
        order = next.map { slotSet.contains($0) ? iterator.next() ?? $0 : $0 }
    }

    func resetOrder() { order = [] }
}
