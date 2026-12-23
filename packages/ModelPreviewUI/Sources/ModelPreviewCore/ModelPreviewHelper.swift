import Foundation
import IsolatedXPC
@_exported import ModelPreviewPolicy
import PlatformServices

public enum ModelPreviewTrust: UInt32, CaseIterable {
    case standard = 1, plugin = 2

    public init?(_ operation: IsolatedOperationID) { self.init(rawValue: operation.rawValue) }

    public var limits: ModelPreviewLimits { self == .plugin ? .plugin : .standard }
    var operation: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    var formats: Set<String> { self == .plugin ? ModelPreviewLimits.pluginExtensions : ModelPreviewFormat.importExtensions }
    var maximumReplyBytes: Int { min(limits.maxPayloadBytes, ModelPreviewAdmission.maximumReplyBytesPerRequest) }

    public func format(of request: IsolatedMessage) -> String? {
        guard request.attachments.files.count == 1, let format = String(data: request.data, encoding: .utf8), formats.contains(format),
              ModelPreviewFileDescriptor.acceptable(request.attachments.files[0].fileDescriptor, maximumSize: limits.maxFileSize) else { return nil }
        return format
    }
}

public extension IsolatedHelper {
    static let modelPreview = modelPreview(executionTime: 20)

    internal static func modelPreview(executionTime: TimeInterval) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumRequests = ModelPreviewAdmission.maximumRequests
        limits.requestLifetime = 240
        limits.startupTime = 30
        limits.cancellationGrace = executionTime
        limits.idleTime = 60
        return IsolatedHelper(name: "ModelPreviewService", operations: ModelPreviewTrust.allCases.map { trust in
            IsolatedOperation(id: trust.operation, maximumRequestBytes: 16, maximumReplyBytes: IsolatedMessage.maximumInlineBytes,
                              timeLimit: executionTime, requestAttachments: IsolatedAttachmentCount(files: 1),
                              replyAttachments: IsolatedAttachmentCount(surfaces: 1), validateRequest: { trust.format(of: $0) != nil },
                              validateReply: { reply, _ in reply.bulkCount.map { (1 ... trust.maximumReplyBytes).contains($0) } ?? false })
        }, limits: limits)
    }
}
