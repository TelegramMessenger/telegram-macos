import Foundation

public extension UserDefaults {
    #if canImport(Darwin)
    static var settings: UserDefaults { standard }
    #else
    static let settings: UserDefaults = SavedDefaults()
    #endif
}

#if !canImport(Darwin)
class SavedDefaults: UserDefaults {
    static let delay = 0.25
    private static let savesAtExit: Void = { atexit { _ = UserDefaults.standard.synchronize() } }()
    private let queue = DispatchQueue(label: "PlatformServices.SavedDefaults", qos: .utility)
    private let lock = NSLock()
    private var isWaiting = false

    override init?(suiteName: String?) {
        super.init(suiteName: suiteName)
        Self.savesAtExit
    }

    override func object(forKey key: String) -> Any? { UserDefaults.standard.object(forKey: key) }

    override func dictionaryRepresentation() -> [String: Any] { UserDefaults.standard.dictionaryRepresentation() }

    override func set(_ value: Any?, forKey key: String) {
        super.set(value, forKey: key)
        changed()
    }

    override func removeObject(forKey key: String) {
        super.removeObject(forKey: key)
        changed()
    }

    override func synchronize() -> Bool {
        saveSoon()
        return true
    }

    func save() { _ = UserDefaults.standard.synchronize() }

    private func changed() {
        saveSoon()
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
    }

    private func saveSoon() {
        let isFirst = lock.withLock { () -> Bool in
            defer { isWaiting = true }
            return !isWaiting
        }
        guard isFirst else { return }
        queue.asyncAfter(deadline: .now() + Self.delay, execute: DispatchWorkItem { [self] in
            lock.withLock { isWaiting = false }
            save()
        })
    }
}
#endif
