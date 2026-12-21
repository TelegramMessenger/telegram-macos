import Foundation

public enum ImageDecodeCacheLookup {
    private final class Attempt: NSObject {
        var missed = false
    }

    private static let key = "org.telegram.ImageDecode.cacheLookup"

    public static var isActive: Bool {
        Thread.current.threadDictionary[key] is Attempt
    }

    static var hasMissed: Bool {
        (Thread.current.threadDictionary[key] as? Attempt)?.missed == true
    }

    public static func recordMiss() {
        (Thread.current.threadDictionary[key] as? Attempt)?.missed = true
    }

    public static func perform<Value>(_ body: () -> Value) -> (value: Value, missed: Bool) {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[key] as? Attempt
        let attempt = Attempt()
        dictionary[key] = attempt
        defer {
            if let previous {
                previous.missed = previous.missed || attempt.missed
                dictionary[key] = previous
            } else {
                dictionary.removeObject(forKey: key)
            }
        }
        let value = body()
        return (value, attempt.missed)
    }
}
