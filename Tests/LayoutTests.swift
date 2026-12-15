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
        precondition(!layout.visible(id: "c", behindDivider: false))
        layout.mode = .grid
        precondition(layout.visible(id: "c", behindDivider: false))
        layout.move("d", to: "a", visible: items.map(\.id))
        precondition(layout.sorted(items).map(\.id) == ["d", "a", "b", "c"])
        layout.setExcluded("a", true)
        precondition(!layout.visible(id: "a", behindDivider: true))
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
        saved.includePinned = true
        precondition(saved.visible(id: "a", behindDivider: false))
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
        print("Layout tests passed")
    }
}
