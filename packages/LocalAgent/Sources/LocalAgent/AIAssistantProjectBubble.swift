import Foundation

public struct AIAssistantProjectBubble: Equatable {
    public typealias Resolve = (String, @escaping (Result<AIAssistantProjectBubble, AIAssistantProjectBubble.Failure>) -> Void) -> Void

    public struct Failure: Error, Equatable {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    public let name: String
    public let entry: String
    public let files: [String: String]

    public static let wait: TimeInterval = 30

    public init(name: String, entry: String, files: [String: String]) {
        self.name = name
        self.entry = entry
        self.files = files
    }

    static func resolve(_ project: String, with handler: Resolve?) -> Result<AIAssistantProjectBubble, Failure> {
        guard let handler else {
            return .failure(Failure("Telegram can't show add-on projects in this chat right now"))
        }
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var outcome: Result<AIAssistantProjectBubble, Failure>?
        let run = {
            handler(project) { result in
                lock.lock()
                if outcome == nil {
                    outcome = result
                    done.signal()
                }
                lock.unlock()
            }
        }
        if Thread.isMainThread {
            run()
            let deadline = Date(timeIntervalSinceNow: wait)
            while Date() < deadline {
                lock.lock()
                let waiting = outcome == nil
                lock.unlock()
                guard waiting else { break }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
        } else {
            DispatchQueue.main.async(execute: run)
            _ = done.wait(timeout: .now() + wait)
        }
        lock.lock()
        defer { lock.unlock() }
        return outcome ?? .failure(Failure("Telegram didn't prepare the project in time; try again"))
    }
}
