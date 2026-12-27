import Foundation

public final class SystemFormats<Value> {
    private let lock = NSLock()
    private let make: (Locale) -> Value
    private var made: (identifier: String, value: Value)?

    public init(_ make: @escaping (Locale) -> Value) {
        self.make = make
        _ = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.forget()
        }
    }

    private func forget() { lock.withLock { made = nil } }

    public var value: Value {
        lock.withLock {
            let locale = SystemLanguage.formats
            if let made, made.identifier == locale.identifier { return made.value }
            let value = make(locale)
            made = (locale.identifier, value)
            return value
        }
    }
}
