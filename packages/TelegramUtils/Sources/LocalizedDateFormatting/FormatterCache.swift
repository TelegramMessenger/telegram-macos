import Foundation
import PlatformServices

public enum FormatterCache {
    private final class Storage {
        let locale: String
        let timeZone: String
        var dateFormatters: [String: DateFormatter] = [:]
        var templates: [String: String] = [:]

        init(locale: String, timeZone: String) {
            self.locale = locale
            self.timeZone = timeZone
        }
    }

    private static let lock = NSLock()
    private static var current: Storage?
    private static let capacity = 64

    private static let observers: [NSObjectProtocol] = {
        let names: [Notification.Name] = [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange]
        return names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: { _ in
                lock.lock()
                current = nil
                lock.unlock()
            })
        }
    }()

    private static func lockStorage() -> Storage {
        _ = observers
        let locale = SystemLanguage.formats.identifier
        let timeZone = NSTimeZone.default.identifier
        lock.lock()
        if let current, current.locale == locale, current.timeZone == timeZone {
            return current
        }
        let storage = Storage(locale: locale, timeZone: timeZone)
        current = storage
        return storage
    }

    public static func dateFormatter(_ key: String, _ configure: (DateFormatter) -> Void) -> DateFormatter {
        let storage = lockStorage()
        if let formatter = storage.dateFormatters[key] {
            lock.unlock()
            return formatter
        }
        lock.unlock()
        let formatter = DateFormatter()
        formatter.locale = SystemLanguage.formats
        formatter.timeZone = NSTimeZone.default
        configure(formatter)
        lock.lock()
        defer { lock.unlock() }
        if let stored = storage.dateFormatters[key] {
            return stored
        }
        if storage.dateFormatters.count >= capacity {
            storage.dateFormatters.removeAll()
        }
        storage.dateFormatters[key] = formatter
        return formatter
    }

    public static func dateFormat(fromTemplate template: String) -> String? {
        let storage = lockStorage()
        if let format = storage.templates[template] {
            lock.unlock()
            return format
        }
        lock.unlock()
        guard let format = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: SystemLanguage.formats) else {
            return nil
        }
        lock.lock()
        if storage.templates.count >= capacity && storage.templates[template] == nil {
            storage.templates.removeAll()
        }
        storage.templates[template] = format
        lock.unlock()
        return format
    }
}
