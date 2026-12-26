import Foundation

public final class SystemFormats<Value> {
    private let lock = NSLock()
    private let make: (Locale) -> Value
    private var made: (locale: Locale, value: Value)?

    public init(_ make: @escaping (Locale) -> Value) { self.make = make }

    public var value: Value {
        let locale = SystemLanguage.formats
        return lock.withLock {
            if let made, made.locale == locale { return made.value }
            let value = make(locale)
            made = (locale, value)
            return value
        }
    }
}
