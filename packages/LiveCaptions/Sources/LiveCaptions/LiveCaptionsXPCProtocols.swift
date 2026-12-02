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
    public static let libraryVersion: Int32 = 3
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
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func decode(_ data: Data) -> [Float]? {
        guard data.count % MemoryLayout<Float>.size == 0, data.count / MemoryLayout<Float>.size <= maximumAppendSamples else {
            return nil
        }
        return data.withUnsafeBytes { raw in
            raw.bindMemory(to: Float.self).map { $0.isFinite ? min(1, max(-1, $0)) : 0 }
        }
    }
}
