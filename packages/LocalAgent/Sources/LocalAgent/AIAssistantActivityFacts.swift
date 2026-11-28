import Foundation

public struct AIAssistantActivityFacts: Equatable {
    public let state: String?
    public let title: String?
    public let task: Int?
    public let hasTask: Bool
    public let keeps: Bool
    public let end: Int32?
    public let continueTarget: Int32?

    public static let keepKey = "keep"
    public static let continueKey = "continue"

    public var isRunning: Bool {
        return state == "running"
    }

    public func isFinishedTurn(now: Int32, settle: Int32, goalPrefix: String) -> Bool {
        guard state == "done", !hasTask, !keeps, title?.hasPrefix(goalPrefix) != true, let end else {
            return false
        }
        return Int64(now) - Int64(end) >= Int64(settle)
    }

    init(_ object: [String: Any]) {
        state = object["state"] as? String
        title = object["ti"] as? String
        task = (object["task"] as? NSNumber)?.intValue
        hasTask = object["task"] != nil
        keeps = object[AIAssistantActivityFacts.keepKey] != nil
        end = (object["end"] as? NSNumber)?.int32Value
        continueTarget = (object[AIAssistantActivityFacts.continueKey] as? NSNumber)?.int32Value
    }

    static func parse(_ data: String) -> AIAssistantActivityFacts? {
        return ((try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any]).map(AIAssistantActivityFacts.init)
    }

    private struct Key: Hashable {
        let data: String

        func hash(into hasher: inout Hasher) {
            let sampled: Void? = data.utf8.withContiguousStorageIfAvailable { bytes in
                hasher.combine(bytes.count)
                hasher.combine(bytes: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: bytes.prefix(Key.sample))))
                hasher.combine(bytes: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: bytes.suffix(Key.sample))))
            }
            if sampled == nil {
                hasher.combine(data.utf8.count)
            }
        }

        static func == (left: Key, right: Key) -> Bool {
            let same = left.data.utf8.withContiguousStorageIfAvailable { first in
                right.data.utf8.withContiguousStorageIfAvailable { second -> Bool in
                    guard first.count == second.count else {
                        return false
                    }
                    guard let one = first.baseAddress, let other = second.baseAddress else {
                        return true
                    }
                    return one == other || memcmp(one, other, first.count) == 0
                }
            }
            if let same, let same {
                return same
            }
            return left.data.utf8.elementsEqual(right.data.utf8)
        }

        static let sample = 48
    }

    static let remembered = 1024
    private static let lock = NSLock()
    private static var known: [Key: AIAssistantActivityFacts?] = [:]

    public static func read(_ data: String) -> AIAssistantActivityFacts? {
        let key = Key(data: data)
        lock.lock()
        if let found = known[key] {
            lock.unlock()
            return found
        }
        lock.unlock()
        let facts = parse(data)
        guard facts?.isRunning != true else {
            return facts
        }
        lock.lock()
        if known.count >= remembered {
            known.removeAll(keepingCapacity: true)
        }
        known[key] = facts
        lock.unlock()
        return facts
    }

    static var rememberedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return known.count
    }

    static func forgetAll() {
        lock.lock()
        known.removeAll()
        lock.unlock()
    }
}
