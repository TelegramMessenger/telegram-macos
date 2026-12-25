import Foundation

public extension UserDefaults {
    #if canImport(Darwin)
    static var settings: UserDefaults { standard }
    #else
    static let settings: UserDefaults = SavedDefaults()
    #endif
}

class SavedDefaults: UserDefaults {
    static let delay = 0.25
    var retryDelay = 30.0
    private static let savesAtExit: Void = { atexit { (UserDefaults.settings as? SavedDefaults)?.save() } }()
    private let copy = SettingsCopy.ofThisApp
    private let saving = NSLock()
    private let queue = DispatchQueue(label: "PlatformServices.SavedDefaults", qos: .utility)
    private let lock = NSLock()
    private var due = DispatchTime.distantFuture

    override init?(suiteName: String?) {
        super.init(suiteName: suiteName)
        Self.savesAtExit
        if copy?.restore() == true { _ = UserDefaults.standard.synchronize() }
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

    func save() {
        let isSaved = saving.withLock { copy?.save(write: UserDefaults.standard.synchronize) ?? UserDefaults.standard.synchronize() }
        if !isSaved { saveSoon(after: retryDelay) }
    }

    private func changed() {
        saveSoon()
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
    }

    private func saveSoon(after delay: TimeInterval = SavedDefaults.delay) {
        let time = DispatchTime.now() + delay
        let isNext = lock.withLock { () -> Bool in
            guard time < due else { return false }
            due = time
            return true
        }
        guard isNext else { return }
        queue.asyncAfter(deadline: time, execute: DispatchWorkItem { [self] in
            let isDue = lock.withLock { () -> Bool in
                guard due == time else { return false }
                due = .distantFuture
                return true
            }
            if isDue { save() }
        })
    }
}
