
public final class QueueHandoff<Object: AnyObject> {
    private var object: Object?

    public init(_ object: Object?) {
        self.object = object
    }

    public func take() -> Object? {
        let object = self.object
        self.object = nil
        return object
    }
}
