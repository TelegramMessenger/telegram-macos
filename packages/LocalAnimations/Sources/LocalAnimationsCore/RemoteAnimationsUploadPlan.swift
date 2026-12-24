#if DEBUG
import Foundation

public struct RemoteAnimationsPostedDocument {
    public let messageId: Int32
    public let fileName: String?
    public let caption: String
    public let size: Int64
    public let data: () -> Data?

    public init(messageId: Int32, fileName: String?, caption: String, size: Int64, data: @escaping () -> Data?) {
        self.messageId = messageId
        self.fileName = fileName
        self.caption = caption
        self.size = size
        self.data = data
    }
}

public struct RemoteAnimationsHistoryWindow {
    public let messageIds: [Int32]
    public let documents: [RemoteAnimationsPostedDocument]

    public init(messageIds: [Int32], documents: [RemoteAnimationsPostedDocument]) {
        self.messageIds = messageIds
        self.documents = documents
    }
}

public enum RemoteAnimationsSendResult {
    case left
    case failed
    case timedOut
}

public final class RemoteAnimationsUploadPlan {
    public struct Outcome {
        public let posted: [String: Int32]
        public let unconfirmed: [String]
        public let mismatched: [String]
        public let postsMade: Int
        public let stoppedEarly: Bool
        public let historyReadable: Bool
    }

    public static let postedSuffix = ".tgs.gz"
    public static let postedFileSuffix = ".bin"

    public static func uploadKey(name: String, ext: String) -> String {
        return ext == "tgs" ? name : remoteResourceKey(name: name, ext: ext)
    }

    private let files: [(name: String, bytes: Data)]
    private let send: (String, Data) -> RemoteAnimationsSendResult
    private let scan: (Int32) -> RemoteAnimationsHistoryWindow?
    private let sleep: (TimeInterval) -> Void
    private let log: (String) -> Void
    private let confirmAttempts: Int
    private let confirmInterval: TimeInterval
    private let postDelay: TimeInterval
    private let sizes: Set<Int64>

    private var maxSeenId: Int32 = 0
    private var inspected = Set<Int32>()
    private var posted: [String: Int32] = [:]
    private var mismatched = Set<String>()
    private var postsMade = 0

    public init(files: [(name: String, bytes: Data)], confirmAttempts: Int = 6, confirmInterval: TimeInterval = 10, postDelay: TimeInterval = 2, send: @escaping (String, Data) -> RemoteAnimationsSendResult, scan: @escaping (Int32) -> RemoteAnimationsHistoryWindow?, sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }, log: @escaping (String) -> Void) {
        self.files = files
        self.confirmAttempts = confirmAttempts
        self.confirmInterval = confirmInterval
        self.postDelay = postDelay
        self.send = send
        self.scan = scan
        self.sleep = sleep
        self.log = log
        self.sizes = Set(files.map { Int64($0.bytes.count) })
    }

    public static func nameHint(fileName: String?, caption: String) -> String? {
        for value in [fileName ?? "", caption.trimmingCharacters(in: .whitespacesAndNewlines)] {
            if value.hasSuffix(postedSuffix) {
                return String(value.dropLast(postedSuffix.count))
            }
            if value.hasSuffix(".tgs") {
                return String(value.dropLast(4))
            }
            if value.hasSuffix(postedFileSuffix) {
                return String(value.dropLast(postedFileSuffix.count))
            }
        }
        return nil
    }

    private func absorb(_ window: RemoteAnimationsHistoryWindow) {
        if let last = window.messageIds.max() {
            self.maxSeenId = max(self.maxSeenId, last)
        }
        for document in window.documents.sorted(by: { $0.messageId < $1.messageId }) {
            self.maxSeenId = max(self.maxSeenId, document.messageId)
            guard self.inspected.insert(document.messageId).inserted else {
                continue
            }
            let hint = RemoteAnimationsUploadPlan.nameHint(fileName: document.fileName, caption: document.caption)
            let hinted = hint.flatMap { name in self.files.first(where: { $0.name == name }) }
            guard hinted != nil || self.sizes.contains(document.size) else {
                continue
            }
            guard let data = document.data() else {
                self.log("message \(document.messageId): cannot download it")
                self.inspected.remove(document.messageId)
                continue
            }
            let matches = self.files.filter { $0.bytes == data }.map { $0.name }
            if matches.isEmpty {
                if let hinted = hinted, self.posted[hinted.name] == nil {
                    self.mismatched.insert(hinted.name)
                    self.log("\(hinted.name): message \(document.messageId) carries its name but different bytes")
                }
                continue
            }
            for name in matches where self.posted[name] == nil {
                self.posted[name] = document.messageId
                self.mismatched.remove(name)
                self.log("\(name): found as \(document.messageId)")
            }
        }
    }

    private func readRecent() -> Bool {
        guard let window = self.scan(max(0, self.maxSeenId - 10)) else {
            self.log("cannot read the latest channel history")
            return false
        }
        self.absorb(window)
        return true
    }

    private func readAll() -> Bool {
        var from: Int32 = 0
        var emptyWindows = 0
        while emptyWindows < 3 {
            guard let window = self.scan(from) else {
                self.log("cannot read the channel history after \(from)")
                return false
            }
            self.absorb(window)
            emptyWindows = window.messageIds.isEmpty ? emptyWindows + 1 : 0
            from += 100
        }
        return true
    }

    public func run() -> Outcome {
        guard self.readAll() else {
            return self.outcome(stoppedEarly: true, historyReadable: false)
        }
        let missing = self.files.filter { self.posted[$0.name] == nil }
        self.log("\(self.files.count - missing.count) already posted, \(missing.count) to post, newest message \(self.maxSeenId)")
        let cap = missing.count
        for (name, bytes) in missing {
            if self.posted[name] != nil {
                continue
            }
            guard self.readRecent() else {
                return self.outcome(stoppedEarly: true, historyReadable: false)
            }
            if self.posted[name] != nil {
                continue
            }
            guard self.postsMade < cap else {
                self.log("post cap of \(cap) reached, stopping")
                return self.outcome(stoppedEarly: true, historyReadable: true)
            }
            self.postsMade += 1
            switch self.send(name, bytes) {
            case .failed:
                self.log("\(name): sending failed")
            case .timedOut:
                self.log("\(name): still in the outgoing queue, checking the channel")
            case .left:
                break
            }
            for attempt in 0 ..< self.confirmAttempts {
                if attempt > 0 {
                    self.sleep(self.confirmInterval)
                }
                _ = self.readRecent()
                if self.posted[name] != nil {
                    break
                }
            }
            if self.posted[name] == nil {
                self.log("\(name): not confirmed; stopping the run")
                return self.outcome(stoppedEarly: true, historyReadable: true)
            }
            self.sleep(self.postDelay)
        }
        return self.outcome(stoppedEarly: false, historyReadable: true)
    }

    private func outcome(stoppedEarly: Bool, historyReadable: Bool) -> Outcome {
        let unconfirmed = self.files.map { $0.name }.filter { self.posted[$0] == nil }
        return Outcome(posted: self.posted, unconfirmed: unconfirmed, mismatched: Array(self.mismatched.filter { self.posted[$0] == nil }).sorted(), postsMade: self.postsMade, stoppedEarly: stoppedEarly, historyReadable: historyReadable)
    }
}
#endif
