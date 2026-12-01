import Foundation

struct LocalAgentSurroundings {
    let before: [LocalAgentMessage]
    let after: [LocalAgentMessage]

    var json: [String: Any] {
        return ["before": before.map { $0.json }, "after": after.map { $0.json }]
    }
}

final class LocalAgentReads<Value> {
    private let lock = NSLock()
    private var next = 0
    private var closed = false
    private var found: [Int: Value] = [:]

    func take(of count: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, next < count else {
            return nil
        }
        next += 1
        return next - 1
    }

    func store(_ index: Int, _ value: Value) {
        lock.lock()
        defer { lock.unlock() }
        if !closed {
            found[index] = value
        }
    }

    func close() -> [Int: Value] {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        return found
    }
}

extension LocalAgentActionDispatcher {
    static let searchContextLimit = 5
    static let searchContextHits = 10
    static let readsAtOnce = 4
    private static let readQueue = DispatchQueue(label: "LocalAgentActionDispatcher.reads", qos: .userInitiated, attributes: .concurrent)

    static func readAtOnce<Value>(_ count: Int, time: TimeInterval, read: @escaping (Int) -> Value?) -> [Int: Value] {
        guard count > 0 else {
            return [:]
        }
        let reads = LocalAgentReads<Value>()
        let group = DispatchGroup()
        let access = LocalAgentOperationAccess.current
        for _ in 0 ..< min(readsAtOnce, count) {
            group.enter()
            readQueue.async {
                while let index = reads.take(of: count) {
                    guard access?.isValid != false else {
                        break
                    }
                    let value = access.map { $0.perform { read(index) } } ?? read(index)
                    if let value, access?.isValid != false {
                        reads.store(index, value)
                    }
                }
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + time)
        return reads.close()
    }

    static func searchContextHits(found: Int, around: Int, maxMessages: Int) -> Int {
        guard around > 0 else {
            return 0
        }
        return min(found, searchContextHits, max(1, maxMessages / (2 * around)))
    }

    func surroundings(_ hits: [(chat: LocalAgentChat, message: LocalAgentMessage)], count: Int, time: TimeInterval? = nil) -> [Int: LocalAgentSurroundings] {
        guard count > 0 else {
            return [:]
        }
        let environment = self.environment
        return LocalAgentActionDispatcher.readAtOnce(hits.count, time: min(searchContextTime, time ?? searchContextTime)) { index in
            let hit = hits[index]
            guard let messages = environment.messages(around: hit.message.id, in: hit.chat, count: count), let at = messages.firstIndex(where: { $0.id == hit.message.id }) else {
                return nil
            }
            let before = Array(messages[..<at])
            let after = Array(messages[(at + 1)...])
            return before.isEmpty && after.isEmpty ? nil : LocalAgentSurroundings(before: before, after: after)
        }
    }
}
