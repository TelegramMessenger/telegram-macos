public struct InstantPageHistory<Page> {
    private var pages: [String: Page] = [:]
    private var order: [String] = []
    private var issued = 0
    private var waiting: String?

    public init() {}

    public var stack: [Page] { order.compactMap { pages[$0] } }
    public subscript(key: String) -> Page? { pages[key] }

    public mutating func add(_ page: Page) -> String {
        issued += 1
        let key = "p\(issued)"
        pages[key] = page
        return key
    }

    @discardableResult public mutating func wait(for key: String) -> Page? {
        defer { waiting = key }
        guard let waiting, waiting != key, !order.contains(waiting) else { return nil }
        return release(waiting)
    }

    public mutating func stopWaiting() { waiting = nil }
    public mutating func show(_ keys: [String]) { order = keys }
    @discardableResult public mutating func release(_ key: String) -> Page? { pages.removeValue(forKey: key) }
}
