import Foundation
@_exported import LiveCaptionsContract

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

extension LiveCaptionsXPCInterface {
    public static let bundleName = "LiveCaptionsService.xpc"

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
}
