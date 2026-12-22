public final class PlatformStatusItemSlot {
    private let make: () -> PlatformStatusItem?
    public private(set) var item: PlatformStatusItem?

    public convenience init() {
        self.init { Platform.current.application.makeStatusItem() }
    }

    init(make: @escaping () -> PlatformStatusItem?) {
        self.make = make
    }

    public func show(_ shown: Bool) {
        if shown {
            if item == nil { item = make() }
        } else {
            item?.remove()
            item = nil
        }
    }

    deinit {
        item?.remove()
    }
}
