import Foundation

public final class SystemFormats<Value> {
    private let lock = NSLock()
    private let make: (Locale) -> Value
    private var made: (identifier: String, value: Value)?
    private var observation: PlatformObservation?

    public convenience init(_ make: @escaping (Locale) -> Value) {
        self.init(make) { NotificationCenter.default.observe([NSLocale.currentLocaleDidChangeNotification], $0) }
    }

    init(_ make: @escaping (Locale) -> Value, observe: (@escaping () -> Void) -> PlatformObservation) {
        self.make = make
        observation = observe { [weak self] in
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
