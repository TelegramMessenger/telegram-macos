import LoomCore

public struct PeerMediaPendingTab<Tab: PeerMediaTab>: Equatable {
    public let mode: Tab
    public let until: Double

    public init(mode: Tab, until: Double) { (self.mode, self.until) = (mode, until) }

    var facts: Value { .record(["id": mode.loomMode, "deadline": .double(until)]) }
}

public enum PeerMediaProfileEscape: String { case clearSelection, closeSearch, storyPage, pass }

public struct PeerMediaNavigation<Tab: PeerMediaTab> {
    private let decide: (String, Value) -> Value

    public init(_ decide: @escaping (String, Value) -> Value) { self.decide = decide }

    public func observe(opening: PeerMediaPendingTab<Tab>?, observedAt: Double, loaded: Bool, modes: [Tab],
                        requested: Tab?, initial: Tab?) -> (opening: PeerMediaPendingTab<Tab>?, ready: Tab?) {
        guard case let .record(plan) = decide("observe", .record([
            "opening": opening?.facts ?? .null, "observedAt": .double(observedAt), "loaded": .bool(loaded), "ids": .list(modes.map(\.loomMode)),
            "requested": requested?.loomMode ?? .null, "initial": initial?.loomMode ?? .null,
        ])) else { return (opening, nil) }
        return (plan["keepOpening"] == .bool(true) ? opening : nil, Tab(loomMode: plan["ready"]))
    }

    public func request(_ requested: Tab, loaded: Bool, available: [Tab]) -> (selected: Tab?, pending: Tab?) {
        guard case let .record(plan) = decide("request", .record([
            "requested": requested.loomMode, "loaded": .bool(loaded), "ids": .list(available.map(\.loomMode)),
        ])) else { return (nil, requested) }
        return (Tab(loomMode: plan["selected"]), Tab(loomMode: plan["pending"]))
    }

    public func reselect(_ requested: Tab, shown: Tab?, clickedTab: Bool, hasTable: Bool) -> (animated: Bool, updated: Bool)? {
        guard case let .record(plan) = decide("reselect", .record([
            "requested": requested.loomMode, "shown": shown?.loomMode ?? .null,
            "clicked": .bool(clickedTab), "hasTable": .bool(hasTable),
        ])) else { return nil }
        return (plan["animated"] == .bool(true), plan["updated"] == .bool(true))
    }

    public func changePage(from previous: Tab?, to mode: Tab?, tabs: [Tab]) -> (animated: Bool, updated: Bool) {
        guard case let .record(plan) = decide("changePage", .record([
            "previous": previous?.loomMode ?? .null, "next": mode?.loomMode ?? .null, "ids": .list(tabs.map(\.loomMode)),
        ])) else { return (false, false) }
        return (plan["animated"] == .bool(true), plan["updated"] == .bool(true))
    }

    public func escape(selecting: Bool, showingStoryPage: Bool, searching: Bool = false) -> PeerMediaProfileEscape {
        decide("escape", .record(["selecting": .bool(selecting), "story": .bool(showingStoryPage), "searching": .bool(searching)])).asString.flatMap(PeerMediaProfileEscape.init) ?? .pass
    }
}

extension PeerMediaTab {
    var loomMode: Value { .int(Int(rawValue)) }

    init?(loomMode: Value?) {
        guard let number = loomMode?.asInt, let raw = Int32(exactly: number) else { return nil }
        self.init(rawValue: raw)
    }
}
