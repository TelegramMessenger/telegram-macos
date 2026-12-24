import Foundation
import PlatformServices

public enum ImageDecodeRedraw {
    struct Drawn {
        let client: ImageDecodeClient
        let data: Data
        let options: ImageDecodeOptions
        let image: PlatformImageStorage
    }

    private final class Scope {
        var drawn: [ObjectIdentifier: Drawn] = [:]

        func include(_ scope: Scope) {
            drawn.merge(scope.drawn) { current, _ in current }
        }
    }

    private static let key = "org.telegram.ImageDecode.redraw"
    private static let mainPass = Scope()
    private static let releaseQueue = DispatchQueue(label: "org.telegram.ImageDecode.redraw", qos: .utility)
    private static let lock = NSLock()
    private static var storedReleasesDrawn = true
    private static var storedReleased = 0

    public static var releasesDrawn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return storedReleasesDrawn }
        set { lock.lock(); storedReleasesDrawn = newValue; lock.unlock() }
    }

    public static var releasedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedReleased
    }

    static var isActive: Bool {
        Thread.current.threadDictionary[key] is Scope
    }

    static func record(_ client: ImageDecodeClient, data: Data, options: ImageDecodeOptions, image: PlatformImage?) {
        guard let image, let scope = Thread.current.threadDictionary[key] as? Scope else { return }
        scope.drawn[ObjectIdentifier(image.storage)] = Drawn(client: client, data: data, options: options, image: image.storage)
    }

    public static func perform<Value>(_ body: () -> Value?) -> Value? {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[key] as? Scope
        let scope = Scope()
        dictionary[key] = scope
        let value = body()
        if let previous {
            dictionary[key] = previous
            previous.include(scope)
            return value
        }
        dictionary.removeObject(forKey: key)
        guard value != nil, !scope.drawn.isEmpty, !ImageDecodeCacheLookup.hasMissed, releasesDrawn else { return value }
        if Thread.isMainThread {
            if mainPass.drawn.isEmpty {
                DispatchQueue.main.async {
                    release(mainPass.drawn)
                    mainPass.drawn = [:]
                }
            }
            mainPass.include(scope)
        } else {
            release(scope.drawn)
        }
        return value
    }

    private static func release(_ drawn: [ObjectIdentifier: Drawn]) {
        releaseQueue.async {
            var released = 0
            for item in drawn.values where item.client.releaseDrawn(item) {
                released += 1
            }
            lock.lock()
            storedReleased += released
            lock.unlock()
        }
    }
}
