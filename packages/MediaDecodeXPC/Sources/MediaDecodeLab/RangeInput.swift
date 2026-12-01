import Foundation
import MediaDecodeXPC

final class MediaLabRangeInput: NSObject, MediaDecodeInputXPC {
    let size: Int64
    private let file: FileHandle
    private let queue = DispatchQueue(label: "media.lab.range-input", qos: .userInitiated)

    init(path: String) throws {
        file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        size = Int64(file.seekToEndOfFile())
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        queue.async {
            guard offset >= 0, offset <= self.size, count > 0, count <= 512 * 1024 else { reply(nil); return }
            var bytes = Data(count: min(Int(count), Int(self.size - offset)))
            let size = bytes.count
            let read = bytes.withUnsafeMutableBytes { pread(self.file.fileDescriptor, $0.baseAddress, size, offset) }
            reply(read >= 0 ? bytes.prefix(read) : nil)
        }
    }
}
