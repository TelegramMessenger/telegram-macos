import Foundation

public enum FormatterCache {
    private static let lock = NSLock()
    private static var dateFormatters: [String: DateFormatter] = [:]
    private static var templates: [String: String] = [:]
    private static var decimalSeparators: [String: String] = [:]

    private static let observers: [NSObjectProtocol] = {
        let names: [Notification.Name] = [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange]
        return names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: { _ in
                FormatterCache.reset()
            })
        }
    }()

    private static func reset() {
        lock.lock()
        dateFormatters.removeAll()
        templates.removeAll()
        decimalSeparators.removeAll()
        lock.unlock()
    }

    private static func environmentKey(_ key: String) -> String {
        _ = observers
        return key + "|" + Locale.current.identifier + "|" + TimeZone.current.identifier
    }

    public static func dateFormatter(_ key: String, _ configure: (DateFormatter) -> Void) -> DateFormatter {
        let fullKey = environmentKey(key)
        lock.lock()
        if let formatter = dateFormatters[fullKey] {
            lock.unlock()
            return formatter
        }
        lock.unlock()
        let formatter = DateFormatter()
        configure(formatter)
        lock.lock()
        if dateFormatters.count >= 64 {
            dateFormatters.removeAll()
        }
        let stored = dateFormatters[fullKey] ?? formatter
        dateFormatters[fullKey] = stored
        lock.unlock()
        return stored
    }

    public static func dateFormat(fromTemplate template: String) -> String? {
        let fullKey = environmentKey(template)
        lock.lock()
        if let format = templates[fullKey] {
            lock.unlock()
            return format
        }
        lock.unlock()
        guard let format = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: Locale.current) else {
            return nil
        }
        lock.lock()
        templates[fullKey] = format
        lock.unlock()
        return format
    }

    public static var decimalSeparator: String {
        let fullKey = environmentKey("decimal")
        lock.lock()
        if let separator = decimalSeparators[fullKey] {
            lock.unlock()
            return separator
        }
        lock.unlock()
        let separator = NumberFormatter().decimalSeparator ?? "."
        lock.lock()
        decimalSeparators[fullKey] = separator
        lock.unlock()
        return separator
    }
}
