import Foundation

public extension UserDefaults {
    static func announceSettingsChange() { NotificationCenter.default.post(name: didChangeNotification, object: standard) }

    #if canImport(Darwin)
    static var settings: UserDefaults { standard }
    #else
    static let settings: UserDefaults = SavedDefaults()

    static func removeSettings() -> Bool { (settings as? SavedDefaults)?.remove() ?? false }
    #endif
}

class SavedDefaults: UserDefaults {
    static let delay = 0.25
    var retryDelay = 30.0
    private static let savesAtExit: Void = { atexit { (UserDefaults.settings as? SavedDefaults)?.save() } }()
    private static let currentApplication = "kCFPreferencesCurrentApplication"
    private let copy: SettingsCopy?
    private let isStandard: Bool
    private let saving = NSLock()
    private let queue = DispatchQueue(label: "PlatformServices.SavedDefaults", qos: .utility)
    private let lock = NSLock()
    private var due = DispatchTime.distantFuture
    private var previous: [String: Any]?
    private var removed = Set<String>()
    private var original: [String: Any] = [:]
    private var isRemoved = false

    override convenience init?(suiteName: String?) {
        self.init(suiteName: suiteName, copy: suiteName == nil ? .ofThisApp : nil)
        Self.savesAtExit
    }

    init?(suiteName: String?, copy: SettingsCopy?) {
        isStandard = suiteName == nil
        self.copy = copy
        super.init(suiteName: suiteName)
        guard let copy else { return }
        let restored = copy.restore(requiresLock: !copy.usesFoundation)
        if copy.usesFoundation {
            if restored { _ = UserDefaults.standard.synchronize() }
        } else {
            if copy.hasLegacyFile { original = values }
            if let stored = try? copy.values() { load(stored, from: copy) }
        }
    }

    override func object(forKey key: String) -> Any? { isStandard ? UserDefaults.standard.object(forKey: key) : super.object(forKey: key) }

    override func dictionaryRepresentation() -> [String: Any] { isStandard ? UserDefaults.standard.dictionaryRepresentation() : super.dictionaryRepresentation() }

    override func set(_ value: Any?, forKey key: String) {
        if value == nil { recordRemoval(key) }
        super.set(value, forKey: key)
        changed()
    }

    override func removeObject(forKey key: String) {
        recordRemoval(key)
        super.removeObject(forKey: key)
        changed()
    }

    override func synchronize() -> Bool { saveSoon(); return true }

    func remove() -> Bool {
        saving.withLock {
            isRemoved = true
            return copy?.remove() ?? true
        }
    }

    func save() {
        let isSaved = saving.withLock {
            if isRemoved { return true }
            guard let copy else { return super.synchronize() }
            if copy.usesFoundation { return copy.save(write: UserDefaults.standard.synchronize) }
            return copy.save(requiresLock: true) {
                guard let stored = try? copy.values() else { return false }
                if previous == nil { load(stored, from: copy) }
                let current = values
                var merged = stored
                for (key, _) in previous ?? [:] where current[key] == nil { merged.removeValue(forKey: key) }
                for (key, value) in current where !Self.isSame(previous?[key], value) { merged[key] = value }
                guard copy.write(merged) else { return false }
                previous = current
                return true
            }
        }
        if !isSaved { saveSoon(after: retryDelay) }
    }

    private var values: [String: Any] {
        _ = UserDefaults.standard.dictionaryRepresentation()
        return UserDefaults.standard.persistentDomain(forName: Self.currentApplication) ?? [:]
    }

    private static func isSame(_ one: Any?, _ other: Any?) -> Bool {
        NSArray(array: one.map { [$0] } ?? []).isEqual(to: other.map { [$0] } ?? [])
    }

    private func recordRemoval(_ key: String) {
        if copy?.usesFoundation == false { saving.withLock { if previous == nil { removed.insert(key) } } }
    }

    private func load(_ stored: [String: Any], from copy: SettingsCopy) {
        defer {
            original.removeAll()
            previous = stored
            removed.removeAll()
        }
        if copy.prefersLegacyFile(for: original) { return }
        var known = values
        if !original.isEmpty, FileManager.default.fileExists(atPath: copy.file.path) {
            for (key, value) in original where Self.isSame(known[key], value) {
                known.removeValue(forKey: key)
                if stored[key] == nil { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        for (key, value) in stored where known[key] == nil && !removed.contains(key) {
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    private func changed() {
        saveSoon()
        UserDefaults.announceSettingsChange()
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
