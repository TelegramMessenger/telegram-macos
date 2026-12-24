public struct PeerMediaTabRequest<Tab: PeerMediaTab> {
    public var opening: PeerMediaPendingTab<Tab>?
    public private(set) var tab: Tab?
    private var fallback: Tab?

    public init(opening: PeerMediaPendingTab<Tab>? = nil) { self.opening = opening }

    public mutating func clear() { (opening, tab, fallback) = (nil, nil, nil) }

    public mutating func replace(with tab: Tab) {
        clear()
        self.tab = tab
    }

    public mutating func next(_ navigation: PeerMediaNavigation<Tab>, loaded: Bool, available: [Tab], declared: [String]?) -> Tab? {
        guard let tab else { return nil }
        let resolution = navigation.request(tab, loaded: loaded, available: available)
        guard let selected = resolution.selected, selected != fallback, declared == available.map({ "\($0.rawValue)" }) else { return nil }
        self.tab = resolution.pending
        fallback = resolution.pending == nil ? nil : selected
        return selected
    }
}
