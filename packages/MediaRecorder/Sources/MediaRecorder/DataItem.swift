import Foundation
import OpusBinding

final class DataItem : TGDataItem {
    let path: String
    init(path: String) {
        self.path = path
        super.init()
    }
    init(path: String, initialData: Data) {
        self.path = path
        super.init()
        super.appendData(initialData)
    }
    override func replaceData(_ data: Data!) -> Bool {
        guard let data else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            return false
        }
        return super.replaceData(data)
    }
    override func appendData(_ data: Data!) {
        if !FileManager.default.fileExists(atPath: self.path) {
            FileManager.default.createFile(atPath: self.path, contents: self.data(), attributes: nil)
        }
        let fd = Darwin.open(self.path, O_WRONLY | O_APPEND)
        if fd >= 0 {
            var pending = data.map { [UInt8]($0) } ?? []
            while !pending.isEmpty {
                let written = Darwin.write(fd, pending, pending.count)
                if written > 0 {
                    pending.removeFirst(min(written, pending.count))
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            Darwin.fsync(fd)
            Darwin.close(fd)
        }
        super.appendData(data)
    }
}
