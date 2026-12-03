from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/LocalAgent/Sources/LocalAgent/AIAssistantHistory.swift').read_text()
if 'MediaDecodeClient' not in source:
    from beta_scope import verify_beta
    verify_beta('packages/LocalAgent/Sources/LocalAgent/AIAssistantHistory.swift')
    raise SystemExit(0)
fields = source[source.index('    public var mediaUpdated:'):source.index('    public static func settledStatusCards')]
methods = source[source.index('    @discardableResult\n    public func appendIncoming'):source.index('    public func attachmentURL')]
fixture = '''
import Foundation
import CoreMedia
import CoreGraphics
import ImageIO

public struct AIAssistantRecord {
    public struct IncomingFile {
        var name: String
        var mimeType = "video/mp4"
        var data = Data([1])
        var voiceDuration: Int? = nil
        var waveform: Data? = nil
        var pixelSize: (width: Int32, height: Int32)? = nil
    }
    public struct Attachment {
        var fileName: String
        var name: String
        var mimeType: String
        var size: Int64
        var width: Int32? = nil
        var height: Int32? = nil
        var duration: Double? = nil
        var thumbnail: String? = nil
        static func isVideoName(_ name: String, mimeType: String) -> Bool { mimeType.hasPrefix("video/") }
    }
    public struct Voice { var fileName: String; var duration: Int; var waveform: Data?; var size: Int64 }
    var id: Int32
    var attachment: Attachment?
}
struct MediaDecodeInfo {
    let width = 1920
    let height = 1080
    let sampleAspectRatio = 1.0
    let displayTransform = CGAffineTransform.identity
    let duration = CMTime(value: 3, timescale: 1)
}
struct MediaDecodeVideoFrame {}
enum MediaDecodeOutput { case video(MediaDecodeVideoFrame) }
enum MediaDecodeError: Error, Equatable { case poisoned, interrupted, unavailable, busy, rejected, invalidReply, closed }
final class MediaDecodeStream {
    let info = MediaDecodeInfo()
    var closes = 0
    var seeks: [Double] = []
    func seek(to time: CMTime, completion: (Bool) -> Void) { seeks.append(time.seconds); completion(true) }
    func read(completion: (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { completion(.success(.video(MediaDecodeVideoFrame()))) }
    func close() { closes += 1 }
}
final class MediaDecodeClient {
    static let shared = MediaDecodeClient()
    var requests: [(Result<MediaDecodeStream, MediaDecodeError>) -> Void] = []
    func open(path: String, audio: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) { requests.append(completion) }
}
enum MediaDecodeImages {
    static func image(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize) -> CGImage? { nil }
}
public final class AIAssistantHistory {
    var records: [AIAssistantRecord] = []
    func storeVoice(_ data: Data) -> String? { "voice" }
    func storeAttachment(_ data: Data, name: String) -> String? { name }
    func storedURL(_ path: String) -> URL { URL(fileURLWithPath: "/tmp/" + path) }
    func attachmentURL(_ attachment: AIAssistantRecord.Attachment) -> URL { storedURL(attachment.fileName) }
    func update(id: Int32, _ body: (inout AIAssistantRecord) -> Void) {
        if let index = records.firstIndex(where: { $0.id == id }) { body(&records[index]) }
    }
    func append(outgoing: Bool, text: String, voice: AIAssistantRecord.Voice? = nil, attachment: AIAssistantRecord.Attachment? = nil) -> AIAssistantRecord {
        let record = AIAssistantRecord(id: Int32(records.count + 1), attachment: attachment)
        records.append(record)
        return record
    }
'''
program = '''
}
func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
let history = AIAssistantHistory()
var updates = 0
history.mediaUpdated = { updates += 1 }
let record = history.appendIncoming(file: .init(name: "video.mp4"), caption: "")!
precondition(record.attachment?.duration == nil && MediaDecodeClient.shared.requests.count == 1)
let stream = MediaDecodeStream()
MediaDecodeClient.shared.requests.removeFirst()(.success(stream))
drain()
precondition(history.records[0].attachment?.duration == 3 && history.records[0].attachment?.width == 1920 && updates == 1 && stream.closes == 1 && stream.seeks == [0.5])
_ = history.appendIncoming(file: .init(name: "removed.mp4"), caption: "")
history.records.removeLast()
MediaDecodeClient.shared.requests.removeFirst()(.success(MediaDecodeStream()))
drain()
precondition(updates == 1 && history.records.count == 1)
var released: AIAssistantHistory? = AIAssistantHistory()
weak var weakHistory = released
_ = released?.appendIncoming(file: .init(name: "release.mp4"), caption: "")
released = nil
precondition(weakHistory == nil)
MediaDecodeClient.shared.requests.removeFirst()(.failure(.poisoned))
drain()
for index in 0 ..< 12 { _ = history.appendIncoming(file: .init(name: "batch-\\(index).mp4"), caption: "") }
precondition(MediaDecodeClient.shared.requests.count <= 8)
for _ in 0 ..< 20 {
    let callbacks = MediaDecodeClient.shared.requests
    MediaDecodeClient.shared.requests = []
    callbacks.forEach { $0(.success(MediaDecodeStream())) }
    drain()
}
precondition(history.records.allSatisfy { $0.attachment?.duration == 3 }, "Every queued attachment must receive metadata")
precondition(updates == 13)
_ = history.appendIncoming(file: .init(name: "retry.mp4"), caption: "")
MediaDecodeClient.shared.requests.removeFirst()(.failure(.interrupted))
RunLoop.main.run(until: Date().addingTimeInterval(1.1))
precondition(MediaDecodeClient.shared.requests.count == 1, "Transient metadata failure must retry")
MediaDecodeClient.shared.requests.removeFirst()(.success(MediaDecodeStream()))
drain()
precondition(history.records.last?.attachment?.duration == 3)
_ = history.appendIncoming(file: .init(name: "poison.mp4"), caption: "")
MediaDecodeClient.shared.requests.removeFirst()(.failure(.poisoned))
RunLoop.main.run(until: Date().addingTimeInterval(1.1))
precondition(MediaDecodeClient.shared.requests.isEmpty && history.records.last?.attachment?.duration == nil)
print("7 assistant checks passed: asynchronous append, metadata, stale reply, lifetime, bounded queue")
'''
with tempfile.TemporaryDirectory(prefix='media-assistant-') as directory:
    directory = Path(directory)
    main = directory / 'main.swift'
    program = program.replace('precondition(', 'require(')
    main.write_text('func require(_ value: Bool, _ message: String = "assistant regression") { if !value { fputs("FAIL: \(message)\\n", stderr); exit(1) } }\n' + fixture + fields + methods + program)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'cache'))
    subprocess.run(['xcrun', 'swiftc', '-O', str(main), '-o', str(directory / 'tests')], env=env, check=True)
    raise SystemExit(subprocess.run([str(directory / 'tests')]).returncode)
