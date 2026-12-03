import Foundation

public enum ImageDecodeCacheLookup {
    private final class Attempt: NSObject {
        var missed = false
    }

    private static let key = "org.telegram.ImageDecode.cacheLookup"

    public static var isActive: Bool {
        Thread.current.threadDictionary[key] is Attempt
    }

    private static let countLock = NSLock()
    private static var storedAttempts = 0
    private static var storedMisses = 0

    public static var counts: (attempts: Int, misses: Int) {
        countLock.lock()
        defer { countLock.unlock() }
        return (storedAttempts, storedMisses)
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
        if previous == nil, Thread.isMainThread {
            countLock.lock()
            storedAttempts += 1
            if attempt.missed { storedMisses += 1 }
            countLock.unlock()
        }
        return (value, attempt.missed)
    }
}
