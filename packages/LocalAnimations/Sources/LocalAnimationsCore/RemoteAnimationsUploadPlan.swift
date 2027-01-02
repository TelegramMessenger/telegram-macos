#if DEBUG
import Foundation
import TelegramRust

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

    private var handle: UInt64?
    private let send: (String, Data) -> RemoteAnimationsSendResult
    private let scan: (Int32) -> RemoteAnimationsHistoryWindow?
    private let sleep: (TimeInterval) -> Void
    private let log: (String) -> Void

    public init(files: [(name: String, bytes: Data)], confirmAttempts: Int = 6, confirmInterval: TimeInterval = 10, postDelay: TimeInterval = 2, send: @escaping (String, Data) -> RemoteAnimationsSendResult, scan: @escaping (Int32) -> RemoteAnimationsHistoryWindow?, sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }, log: @escaping (String) -> Void) {
        var input: [UInt8] = [9]
        input.append(littleEndian: Int64(confirmAttempts)); input.append(littleEndian: confirmInterval.bitPattern); input.append(littleEndian: postDelay.bitPattern)
        input.append(littleEndian: UInt64(files.count))
        var prior: [String: Int] = [:]
        for (index, file) in files.enumerated() {
            input.appendUpload(file.name.utf8)
            if let earlier = prior[file.name], files[earlier].bytes == file.bytes {
                input.append(1); input.append(littleEndian: UInt64(earlier))
            } else {
                input.append(0); input.appendUpload(file.bytes); prior[file.name] = index
            }
        }
        self.handle = telegram_remote_animation(0, input, input.count).object
        self.send = send; self.scan = scan; self.sleep = sleep; self.log = log
    }

    deinit { if let handle = self.handle { _ = loom_bridge_free(handle) } }

    private func refused() -> Outcome? { self.log("native animation upload plan refused its command"); return nil }

    public func run() -> Outcome? {
        guard let handle = self.handle else { return self.refused() }
        self.handle = nil; defer { _ = loom_bridge_free(handle) }
        var reply: [UInt8] = [10, 0]
        var window: RemoteAnimationsHistoryWindow?
        while let raw = telegram_remote_animation(handle, reply, reply.count).bytes {
            reply.removeAll(keepingCapacity: false)
            var reader = TelegramRustReader(raw)
            guard let logs = reader.uploadCount(minimum: 8) else { return self.refused() }
            for _ in 0 ..< logs { guard let line = reader.uploadString() else { return self.refused() }; self.log(line) }
            guard let action = reader.u8() else { return self.refused() }
            switch action {
            case 0:
                guard let from = reader.word(Int32.self), reader.offset == raw.count else { return self.refused() }
                window = nil; window = self.scan(from)
                reply = [10, 1, window == nil ? 0 : 1]
                if let window {
                    reply.append(littleEndian: UInt64(window.messageIds.count))
                    for id in window.messageIds { reply.append(littleEndian: id) }
                    reply.append(littleEndian: UInt64(window.documents.count))
                    for document in window.documents {
                        reply.append(littleEndian: document.messageId)
                        reply.append(document.fileName == nil ? 0 : 1)
                        if let name = document.fileName { reply.appendUpload(name.utf8) }
                        reply.appendUpload(document.caption.utf8); reply.append(littleEndian: document.size)
                    }
                }
            case 1:
                guard let source = reader.u64().flatMap(Int.init(exactly:)), let id = reader.word(Int32.self), reader.offset == raw.count,
                      let documents = window?.documents, documents.indices.contains(source), documents[source].messageId == id else { return self.refused() }
                let data = documents[source].data()
                reply = [10, 2, data == nil ? 0 : 1]
                if let data { reply.append(contentsOf: data) }
            case 2:
                window = nil
                guard let name = reader.uploadString() else { return self.refused() }
                switch self.send(name, Data(raw[reader.offset...])) {
                case .left: reply = [10, 3, 0]
                case .failed: reply = [10, 3, 1]
                case .timedOut: reply = [10, 3, 2]
                }
            case 3:
                window = nil
                guard let delay = reader.f64(), reader.offset == raw.count else { return self.refused() }
                self.sleep(delay); reply = [10, 4]
            case 4:
                guard let count = reader.uploadCount(minimum: 12) else { return self.refused() }
                var posted: [String: Int32] = [:]
                for _ in 0 ..< count {
                    guard let name = reader.uploadString(), let id = reader.word(Int32.self) else { return self.refused() }
                    posted[name] = id
                }
                guard let unconfirmed = reader.uploadStrings(), let mismatched = reader.uploadStrings(),
                      let postsMade = reader.u64().flatMap(Int.init(exactly:)), let stopped = reader.u8(), stopped <= 1,
                      let readable = reader.u8(), readable <= 1, reader.offset == raw.count else { return self.refused() }
                return Outcome(posted: posted, unconfirmed: unconfirmed, mismatched: mismatched, postsMade: postsMade, stoppedEarly: stopped != 0, historyReadable: readable != 0)
            default: return self.refused()
            }
        }
        return self.refused()
    }
}

private extension Array where Element == UInt8 {
    mutating func appendUpload(_ value: some Collection<UInt8>) {
        append(littleEndian: UInt64(value.count)); append(contentsOf: value)
    }
}

private extension TelegramRustReader {
    mutating func uploadCount(minimum: Int) -> Int? {
        guard let count = u64().flatMap(Int.init(exactly:)), count <= (bytes.count - offset) / minimum else { return nil }
        return count
    }
    mutating func uploadString() -> String? {
        guard let count = uploadCount(minimum: 1) else { return nil }
        defer { offset += count }
        return String(bytes: bytes[offset ..< offset + count], encoding: .utf8)
    }
    mutating func uploadStrings() -> [String]? {
        guard let count = uploadCount(minimum: 8) else { return nil }
        var result: [String] = []
        for _ in 0 ..< count { guard let value = uploadString() else { return nil }; result.append(value) }
        return result
    }
}
#endif
