public struct PlatformStatusMenuRow {
    public static let separator = PlatformStatusMenuRow("")

    public let title: String
    let image: AnyObject?
    public let isChecked: Bool
    public let children: [PlatformStatusMenuRow]
    public let action: (() -> Void)?
    public var isSeparator: Bool { title.isEmpty && children.isEmpty && action == nil }

    public init(_ title: String, image: AnyObject? = nil, isChecked: Bool = false, children: [PlatformStatusMenuRow] = [], action: (() -> Void)? = nil) {
        self.title = title
        self.image = image
        self.isChecked = isChecked
        self.children = children
        self.action = action
    }
}

public struct PlatformStatusMenu {
    public private(set) var items: [PlatformStatusMenuItem] = []
    private var actions: [String: () -> Void] = [:]

    public init(call: [PlatformStatusMenuRow]) {
        for (index, row) in call.enumerated() { add(row, id: "call \(index)") }
    }

    public init(call: [PlatformStatusMenuRow] = [], accounts: [(id: Int64, row: PlatformStatusMenuRow)], isLocked: Bool, more: [PlatformStatusMenuRow] = [], window: PlatformStatusMenuRow, notifications: PlatformStatusMenuRow? = nil, quit: PlatformStatusMenuRow) {
        self.init(call: call)
        if !call.isEmpty { items.append(.separator) }
        if !isLocked, accounts.count > 1 {
            var accounts = accounts
            if let primary = accounts.firstIndex(where: \.row.isChecked) { accounts.swapAt(primary, 0) }
            for (id, row) in accounts {
                add(row, id: "account \(id)")
                if row.isChecked { items.append(.separator) }
            }
            items.append(.separator)
        }
        for (index, row) in more.enumerated() { add(row, id: "more \(index)") }
        add(window, id: "window")
        if let notifications { add(notifications, id: "notifications") }
        add(quit, id: "quit")
    }

    public func choose(_ id: String) { actions[id]?() }

    private mutating func add(_ row: PlatformStatusMenuRow, id: String) { items.append(item(row, id: id)) }

    private mutating func item(_ row: PlatformStatusMenuRow, id: String) -> PlatformStatusMenuItem {
        guard !row.isSeparator else { return .separator }
        actions[id] = row.action
        let children = row.children.enumerated().map { item($1, id: "\(id) \($0)") }
        return PlatformStatusMenuItem(id: id, title: row.title, isEnabled: row.action != nil || !children.isEmpty, isChecked: row.isChecked, children: children, nativeImage: row.image)
    }
}

public final class PlatformStatusItemMenu {
    private let slot: PlatformStatusItemSlot
    private let make: () -> PlatformStatusMenu?
    private var menu: PlatformStatusMenu?

    public var item: PlatformStatusItem? { slot.item }

    public init(slot: PlatformStatusItemSlot = PlatformStatusItemSlot(), _ make: @escaping () -> PlatformStatusMenu?) {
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
