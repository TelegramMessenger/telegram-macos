import Foundation
import LoomPayloadTransport

@objc public protocol ModelPreviewServiceProtocol: LoomPayloadPagingProtocol {
    func ping(reply: @escaping () -> Void)
    func importModel(_ file: FileHandle, fileExtension: String, request: String, policy: Int32,
                     reply: @escaping (Data?, String?) -> Void)
}

public enum ModelPreviewServiceInterface {
    public static let bundleName = "ModelPreviewService.xpc"
    public static let serviceTimeout: TimeInterval = 20
    public static let maximumRequests = 8
    public static let maximumReplyBytesPerRequest = 128 << 20
    public static let maximumReplyBytes = 256 << 20
    public static let maximumErrorBytes = 4096
    public enum Policy: Int32 { case standard = 1, plugin = 2 }
    public static let clientTimeout: TimeInterval = 30

    public static func make() -> NSXPCInterface {
        return NSXPCInterface(with: ModelPreviewServiceProtocol.self)
    }
}
