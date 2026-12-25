public struct PlatformStatusMenuRow {
    let title: String
    let image: AnyObject?
    let isChecked: Bool
    let action: () -> Void

    public init(_ title: String, image: AnyObject? = nil, isChecked: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.image = image
        self.isChecked = isChecked
        self.action = action
    }
}

public struct PlatformStatusMenu {
    public private(set) var items: [PlatformStatusMenuItem] = []
    private var actions: [String: () -> Void] = [:]

    public init(call: [PlatformStatusMenuRow]) {
        for (index, row) in call.enumerated() { add(row, id: "call \(index)") }
    }

    public init(accounts: [(id: Int64, row: PlatformStatusMenuRow)], isLocked: Bool, window: PlatformStatusMenuRow, quit: PlatformStatusMenuRow) {
        if !isLocked, accounts.count > 1 {
            var accounts = accounts
            if let primary = accounts.firstIndex(where: \.row.isChecked) { accounts.swapAt(primary, 0) }
            for (id, row) in accounts {
                add(row, id: "account \(id)")
                if row.isChecked { items.append(.separator) }
            }
            items.append(.separator)
        }
        add(window, id: "window")
        add(quit, id: "quit")
    }

    public func choose(_ id: String) { actions[id]?() }

    private mutating func add(_ row: PlatformStatusMenuRow, id: String) {
        actions[id] = row.action
        items.append(PlatformStatusMenuItem(id: id, title: row.title, isChecked: row.isChecked, nativeImage: row.image))
    }
}

public final class PlatformStatusItemMenu {
    private let slot: PlatformStatusItemSlot
    private let make: () -> PlatformStatusMenu?
    private var menu: PlatformStatusMenu?

    public var item: PlatformStatusItem? { slot.item }

    public convenience init(_ make: @escaping () -> PlatformStatusMenu?) {
        self.init(slot: PlatformStatusItemSlot(), make)
    }

    init(slot: PlatformStatusItemSlot, _ make: @escaping () -> PlatformStatusMenu?) {
        self.slot = slot
        self.make = make
    }

    @discardableResult
    public func show(_ shown: Bool) -> Bool {
        if !shown { menu = nil }
        guard slot.show(shown) else { return false }
        item?.onMenuOpen = { [weak self] in self?.update() ?? [] }
        item?.onMenuAction = { [weak self] in self?.menu?.choose($0) }
        return true
    }

    public func refresh() {
        guard let item else { return }
        item.setMenu(update())
    }

    private func update() -> [PlatformStatusMenuItem] {
        menu = make()
        return menu?.items ?? []
    }
}
