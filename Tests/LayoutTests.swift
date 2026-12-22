import Foundation

@main enum LayoutTests {
    struct Item: Identifiable { let id: String }
    static func main() {
        let suite = "CleanTray.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = TrayLayout(defaults: defaults)
        let items = ["a", "b", "c", "d"].map { Item(id: $0) }
        precondition(layout.mode == .compact && !layout.includePinned)
        precondition(layout.visible(id: "a", behindDivider: true))
        // Native system bar items (right of divider) must never appear in compact OR grid panels.
        precondition(!layout.visible(id: "c", behindDivider: false))
        layout.mode = .grid
        precondition(!layout.visible(id: "c", behindDivider: false))
        precondition(layout.visible(id: "a", behindDivider: true))
        layout.move("d", to: "a", visible: items.map(\.id))
        precondition(layout.sorted(items).map(\.id) == ["d", "a", "b", "c"])
        // Edge-accurate before/after insertion
        layout.move("d", to: "b", after: false, visible: ["d", "a", "b", "c"])
        precondition(layout.sorted(items).map(\.id) == ["a", "d", "b", "c"])
        layout.move("a", to: "b", after: true, visible: ["a", "d", "b", "c"])
        precondition(layout.sorted(items).map(\.id) == ["d", "b", "a", "c"])
        layout.move("a", to: "d", after: true, visible: ["d", "b", "a", "c"])
        precondition(layout.sorted(items).map(\.id) == ["d", "a", "b", "c"])
        layout.setExcluded("a", true)
        precondition(!layout.visible(id: "a", behindDivider: true))
        // Physical movement and a delayed WindowServer reflow must not leak exclusions.
        precondition(!layout.visible(id: "a", behindDivider: false))
        layout.mode = .compact
        layout.move("d", to: "b", visible: ["d", "b"])
        layout.move("unknown", to: "c", visible: ["d", "b"])
        let saved = TrayLayout(defaults: defaults)
        precondition(saved.order == ["b", "a", "d", "c"])
        precondition(saved.placement(id: "a", behindDivider: true) == .excluded)
        saved.setExcluded("a", false)
        precondition(saved.placement(id: "a", behindDivider: false) == .pinned)
        saved.setMirrored("a", true)
        saved.displayedPins = ["a"]
        precondition(!saved.visible(id: "a", behindDivider: true))
        precondition(TrayLayout(defaults: defaults).placement(id: "a", behindDivider: true) == .pinned)
        saved.setExcluded("a", true)
        precondition(!saved.mirrors.contains("a"))
        precondition(saved.placement(id: "a", behindDivider: true) == .excluded)
        saved.setMirrored("b", true)
        saved.displayedPins = ["b"]
        // Managed pinned item hidden from drawer when displayed on bar and includePinned is false (both compact and grid)
        precondition(!saved.visible(id: "b", behindDivider: true))
        saved.mode = .grid
        precondition(!saved.visible(id: "b", behindDivider: true))
        // includePinned reveals managed pinned items in BOTH compact and grid, while still excluding system bar items
        saved.includePinned = true
        precondition(!saved.visible(id: "a", behindDivider: false))
        precondition(!saved.visible(id: "b", behindDivider: false))
        precondition(saved.visible(id: "b", behindDivider: true))
        saved.mode = .compact
        precondition(saved.visible(id: "b", behindDivider: true))
        precondition(!saved.visible(id: "b", behindDivider: false))
        saved.setMirrored("b", false)
        saved.resetOrder()
        saved.includePinned = false
        precondition(saved.sorted(items).map(\.id) == items.map(\.id))
        // Inserting a pin on the first tile must make it the leftmost item, including after restart.
        saved.setMirrored("a", true)
        saved.setMirrored("b", true)
        saved.setMirrored("c", true)
        saved.move("c", to: "a", visible: ["a","b","c"])
        let reopened = TrayLayout(defaults: defaults)
        let pins = reopened.sorted(items.filter { reopened.mirrors.contains($0.id) })
        precondition(pins.map(\.id) == ["c","a","b"])
        let widths: [CGFloat] = [65, 34, 28]
        let budget = TrayLayout.pinBudget(edge: 957, safeEdge: 825)
        let count = TrayLayout.fit(widths, budget: budget)
        precondition(957 - widths.prefix(count).reduce(0, +) - 32 >= 825)
        precondition(count == 1 && pins.prefix(count).first?.id == "c")
        precondition(TrayLayout.fit(widths, budget: TrayLayout.pinBudget(edge: 850, safeEdge: 825)) == 0)
        precondition(TrayLayout.fit(widths, budget: 127) == 3)
        let crowded = TrayLayout.pinBudget(edge: 910, safeEdge: 825)
        precondition(crowded >= 24 && 910 - 32 - crowded >= 845)
        precondition(TrayLayout.fit([crowded, 24, 24], budget: crowded) == 1)
        reopened.displayedPins = ["c"]
        precondition(!reopened.visible(id: "c", behindDivider: true))
        precondition(reopened.visible(id: "a", behindDivider: true))
        precondition(reopened.visible(id: "b", behindDivider: true))
        // Observed on the 1470pt display: the 48pt Control Center indicator
        // swaps sides when the combined item grows from 32pt to 56pt.
        func rect(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 0, width: width, height: 37) }
        let small = TrayLayout.availableEdge(arrow: rect(911, 32), neighbours: [rect(863, 48)], ltr: true)
        let large = TrayLayout.availableEdge(arrow: rect(839, 56), neighbours: [rect(895, 48)], ltr: true)
        precondition(small == 895 && large == small)
        precondition(TrayLayout.fit([24], budget: TrayLayout.pinBudget(edge: small, safeEdge: 825)) == 0)
        let clear = TrayLayout.availableEdge(arrow: rect(911, 32), neighbours: [], ltr: true)
        precondition(TrayLayout.fit([24,24,61], budget: TrayLayout.pinBudget(edge: clear, safeEdge: 825)) == 2)
        precondition(TrayLayout.availableEdge(arrow: rect(-943, 32), neighbours: [rect(-911,48)], ltr: false) == small)
        precondition(TrayLayout.fit([22,22,61], budget: TrayLayout.groupBudget(edge: clear, safeEdge: 825)) == 2)
        precondition(TrayLayout.fit([22], budget: TrayLayout.groupBudget(edge: small, safeEdge: 825)) == 0)
        print("Layout tests passed")
    }
}
