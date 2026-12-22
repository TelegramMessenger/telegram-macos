public final class PlatformStatusItemSlot {
    private let make: () -> PlatformStatusItem?
    public private(set) var item: PlatformStatusItem?

    public convenience init() {
        self.init { Platform.current.application.makeStatusItem() }
    }

    init(make: @escaping () -> PlatformStatusItem?) {
        self.make = make
    }

    @discardableResult
    public func show(_ shown: Bool) -> Bool {
        if shown {
            guard item == nil else { return false }
            item = make()
            return item != nil
        }
        item?.remove()
        item = nil
        return false
    }

    deinit {
        item?.remove()
    }
}
