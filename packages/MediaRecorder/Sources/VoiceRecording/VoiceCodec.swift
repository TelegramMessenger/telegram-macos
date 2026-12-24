import Foundation

public let voiceSampleRate = 48000
public let voiceFrameSamples = 960

public protocol VoiceCodec {
    func encoder(into file: VoiceFile) -> VoiceEncoder?
    func encoder(continuing file: VoiceFile) -> VoiceEncoder?
    func decoder(path: String) -> VoiceDecoder?
}

public protocol VoiceEncoder: AnyObject {
    var duration: Double { get }
    func write(_ packet: [UInt8]) -> Bool
    func finish() -> Bool
    func flush()
    func pause() -> Bool
    func resume() -> Bool
    func finishedCopy(at path: String) -> Bool
}

public protocol VoiceDecoder: AnyObject {
    func read(into buffer: inout [UInt8], samples: Int) -> Int
}

public protocol VoiceUpload: AnyObject {
    var id: Int64 { get }
    func fileDidChangedSize(_ complete: Bool)
    func stopUpdates()
}

func temporaryVoicePath(_ name: String) -> String {
    return NSTemporaryDirectory() + name + "_" + UUID().uuidString + ".ogg"
}

public func trimVoice(_ path: String, to outputPath: String, start: Double, end: Double, codec: VoiceCodec) -> Bool {
    guard start.isFinite, end.isFinite, start >= 0, end > start,
        let startSample = Int(exactly: (start * Double(voiceSampleRate)).rounded()),
        let endSample = Int(exactly: (end * Double(voiceSampleRate)).rounded()),
        endSample > startSample, let decoder = codec.decoder(path: path) else {
        return false
    }
    let outputURL = URL(fileURLWithPath: outputPath)
    do {
        try Data().write(to: outputURL, options: .withoutOverwriting)
    } catch {
        return false
    }
    var succeeded = false
    defer {
        if !succeeded {
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    let file = VoiceFile(path: outputPath)
    guard let encoder = codec.encoder(into: file) else {
        return false
    }
    let capacity = voiceFrameSamples * 8
    var buffer = [UInt8](repeating: 0, count: capacity * 2)
    var frame: [UInt8] = []
    var cursor = 0
    var copiedSamples = 0

    while cursor < endSample {
        let decoded = decoder.read(into: &buffer, samples: capacity)
        guard decoded >= 0, decoded <= capacity else { return false }
        if decoded == 0 {
            break
        }
        let available = min(decoded, endSample - cursor)
        var index = max(0, startSample - cursor)
        while index < available {
            let count = min(available - index, voiceFrameSamples - frame.count / 2)
            frame += buffer[2 * index ..< 2 * (index + count)]
            copiedSamples += count
            index += count
            if frame.count == voiceFrameSamples * 2 {
                guard encoder.write(frame) else { return false }
                frame.removeAll(keepingCapacity: true)
            }
        }
        cursor += decoded
    }

    guard frame.isEmpty || encoder.write(frame), copiedSamples == endSample - startSample, encoder.finish(),
        let written = try? Data(contentsOf: outputURL), written == file.data else {
        return false
    }
    succeeded = true
    return true
}
