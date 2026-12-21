import Foundation

@objc public protocol LiveCaptionsServiceXPC {
    func ping(reply: @escaping (Bool) -> Void)
    func load(_ recognizer: FileHandle, voiceDetector: FileHandle, threads: Int32, reply: @escaping (String?, [String]) -> Void)
    func open(_ stream: Int64, languages: String, reply: @escaping (Bool) -> Void)
    func append(_ stream: Int64, samples: Data)
    func decodeOrdered(_ stream: Int64, samples: Data, reply: @escaping (Data?) -> Void)
    func finishOrdered(_ stream: Int64, reply: @escaping (Data?) -> Void)
    func close(_ stream: Int64, reply: @escaping () -> Void)
}

@objc public protocol LiveCaptionsClientXPC {
    func events(_ stream: Int64, json: Data)
}

public enum LiveCaptionsXPCInterface {
    public static let bundleName = "LiveCaptionsService.xpc"
    public static let maximumModelBytes = 256 * 1024 * 1024
    public static let maximumVoiceDetectorBytes = 16 * 1024 * 1024
    public static let maximumStreams = 8
    public static let maximumThreads: Int32 = 8
    public static let maximumAppendSamples = 16_000
    public static let maximumLanguagesLength = 256

    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: LiveCaptionsServiceXPC.self)
    }

    public static func client() -> NSXPCInterface {
        return NSXPCInterface(with: LiveCaptionsClientXPC.self)
    }

    public static func embeddedServiceName(bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true).appendingPathComponent(bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    public static func encode(_ samples: [Float]) -> Data {
        var bytes = [UInt8](repeating: 0, count: samples.count * MemoryLayout<Float>.size)
        var byteIndex = 0
        for sample in samples {
            let bits = sample.bitPattern
            bytes[byteIndex] = UInt8(truncatingIfNeeded: bits)
            bytes[byteIndex + 1] = UInt8(truncatingIfNeeded: bits >> 8)
            bytes[byteIndex + 2] = UInt8(truncatingIfNeeded: bits >> 16)
            bytes[byteIndex + 3] = UInt8(truncatingIfNeeded: bits >> 24)
            byteIndex += 4
        }
        return Data(bytes)
    }

    public static func decode(_ data: Data) -> [Float]? {
        guard data.count % MemoryLayout<Float>.size == 0, data.count / MemoryLayout<Float>.size <= maximumAppendSamples else {
            return nil
        }
        let bytes = [UInt8](data)
        let count = bytes.count / MemoryLayout<Float>.size
        var samples = [Float](repeating: 0, count: count)
        var byteIndex = 0
        for index in samples.indices {
            let bits = UInt32(bytes[byteIndex]) | UInt32(bytes[byteIndex + 1]) << 8 | UInt32(bytes[byteIndex + 2]) << 16 | UInt32(bytes[byteIndex + 3]) << 24
            let sample = Float(bitPattern: bits)
            samples[index] = sample.isFinite ? min(1, max(-1, sample)) : 0
            byteIndex += 4
        }
        return samples
    }
}
