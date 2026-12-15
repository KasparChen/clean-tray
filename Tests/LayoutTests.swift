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
        precondition(!saved.visible(id: "a", behindDivider: true))
        precondition(TrayLayout(defaults: defaults).placement(id: "a", behindDivider: true) == .pinned)
        saved.setExcluded("a", true)
        precondition(!saved.mirrors.contains("a"))
        precondition(saved.placement(id: "a", behindDivider: true) == .excluded)
        saved.includePinned = true
        precondition(saved.visible(id: "a", behindDivider: false))
        saved.resetOrder()
        precondition(saved.sorted(items).map(\.id) == items.map(\.id))
        print("Layout tests passed")
    }
}
