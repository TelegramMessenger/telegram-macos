import Foundation
import PlatformServices
import TelegramRust

public final class VoiceFile {
    public let path: String
    public private(set) var data: Data
    public private(set) var isStored = true

    public init(path: String, data: Data = Data()) {
        self.path = path
        self.data = data
    }

    public func replace(with data: Data) -> Bool {
        isStored = (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
        if isStored { self.data = data }
        return isStored
    }

    public func append(_ chunk: Data) {
        data.append(chunk)
        _ = store()
    }

    public func store() -> Bool {
        if !FileManager.default.fileExists(atPath: path) {
            _ = FileManager.default.createFile(atPath: path, contents: nil, attributes: nil)
        }
        isStored = writeMissing()
        return isStored
    }

    var storedDuration: Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber
        let bytes = [UInt8](data.prefix(size?.intValue ?? 0))
        var samples: Int64 = 0
        _ = telegram_sound_stored_samples(0, bytes, bytes.count, &samples, 8)
        return Double(samples) / Double(voiceSampleRate)
    }

    private func writeMissing() -> Bool {
        let files = Platform.current.regularFiles
        guard let end = files.version(ofFile: path)?.size else { return false }
        var pending = Array(data.dropFirst(Int(end)))
        while !pending.isEmpty, let written = files.append(pending, to: path, synchronize: true), written > 0 { pending.removeFirst(written) }
        return pending.isEmpty
    }
}
