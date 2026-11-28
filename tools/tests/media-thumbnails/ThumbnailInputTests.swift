protocol MediaDecodeInputXPC: AnyObject { func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) }
final class MediaBoxFileReader {
    let file: FileHandle
    let contentSize: Int64
    static var bytesRead = 0
    init(path: String) {
        file = FileHandle(forReadingAtPath: path)!
        contentSize = Int64(file.seekToEndOfFile())
    }
    func read(_ buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Int {
        Self.bytesRead += count
        return pread(file.fileDescriptor, buffer, count, offset)
    }
}
enum MediaBoxContent { static func reader(path: String) -> MediaBoxFileReader? { MediaBoxFileReader(path: path) } }
let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let path = directory.appendingPathComponent("growing.mp4")
let header = Data(repeating: 71, count: 65536)
try! header.write(to: path)
let file = FileHandle(forWritingAtPath: path.path)!
file.truncateFile(atOffset: 1024 * 1024 * 1024)
let before = MediaBoxFileReader.bytesRead
let input = IsolatedMediaThumbnailInput(path: path.path, identity: "resource-1", cancelled: { false })!
precondition(MediaBoxFileReader.bytesRead - before <= 131072)
file.seek(toFileOffset: 0)
file.write(Data(repeating: 99, count: header.count))
file.seekToEndOfFile()
file.write(Data(repeating: 88, count: 65536))
let grown = IsolatedMediaThumbnailInput(path: path.path, identity: "resource-1", cancelled: { false })!
precondition(input.resourceIdentity == grown.resourceIdentity)
precondition(input.identity != grown.identity)
let done = DispatchSemaphore(value: 0)
input.read(0, count: 65536) { data in
    precondition(data == header)
    done.signal()
}
precondition(done.wait(timeout: .now() + 2) == .success)
precondition(IsolatedMediaThumbnailInput(path: path.path, identity: "resource-1", cancelled: { true }) == nil)
let fallback = IsolatedMediaThumbnailInput(path: path.path, identity: "resource-1", cancelled: { false }, cloneFile: { _, _ in false })!
fallback.read(0, count: 65536) { data in
    precondition(data == Data(repeating: 99, count: 65536))
    done.signal()
}
precondition(done.wait(timeout: .now() + 2) == .success)
file.seek(toFileOffset: 0)
file.write(header)
fallback.read(0, count: 65536) { data in
    precondition(data == nil)
    done.signal()
}
precondition(done.wait(timeout: .now() + 2) == .success)
precondition(try! FileManager.default.contentsOfDirectory(atPath: directory.path) == ["growing.mp4"])
print("snapshot, growing resource quarantine key, 1-GiB bounded preparation, cancellation and cleanup passed")

let small = directory.appendingPathComponent("small.mp4")
try! Data(repeating: 37, count: 32000).write(to: small)
MediaBoxFileReader.bytesRead = 0
let smallInput = IsolatedMediaThumbnailInput(path: small.path, identity: nil, cancelled: { false })!
precondition(MediaBoxFileReader.bytesRead == 32000, "Identity must not read a small file twice")
smallInput.read(0, count: 32000) { data in
    precondition(data == Data(repeating: 37, count: 32000))
    done.signal()
}
precondition(done.wait(timeout: .now() + 2) == .success)
precondition(MediaBoxFileReader.bytesRead == 32000, "Decode must reuse immutable identity bytes")
