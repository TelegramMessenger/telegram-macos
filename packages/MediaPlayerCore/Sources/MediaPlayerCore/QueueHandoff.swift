
final class QueueHandoff<Object: AnyObject> {
    private var object: Object?

    init(_ object: Object?) {
        self.object = object
    }

    func take() -> Object? {
        let object = self.object
        self.object = nil
        return object
    }
}
