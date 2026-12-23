import Foundation
import LoomAssetClient
import LoomAssetWire
import PlatformServices

public extension IsolatedHelper {
    static let loomAssets = IsolatedHelper(name: "LoomAssetService", operations: LoomAssetServiceInterface.Operation.allCases.map { operation in
        IsolatedOperation(id: operation.isolatedID, maximumRequestBytes: operation.maxInputBytes + LoomAssetEnvelope.headerBytes,
                          maximumReplyBytes: operation.maxReplyBytes + LoomAssetEnvelope.headerBytes, timeLimit: operation.executionSeconds,
                          validateRequest: { LoomAssetEnvelope.decode($0).map { $0.kind == .request && $0.operation == operation } ?? false },
                          validateReply: { reply, request in
                              guard let sent = LoomAssetEnvelope.decode(request) else { return false }
                              return LoomAssetWireMessage.decodeReply(reply, expectedOperation: operation, requestId: sent.requestId, generation: sent.generation) != nil
                          })
    }, maximumConcurrentRequests: 2)
}

extension LoomAssetServiceInterface.Operation {
    var isolatedID: IsolatedOperationID { IsolatedOperationID(rawValue: UInt32(rawValue)) }
}

public enum IsolatedLoomAssets {
    public static func install() { LoomAssetClient.install(.isolated()) }
}

public extension LoomAssetClient {
    static func isolated(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.loomAssets) }) -> LoomAssetClient {
        .wire { IsolatedAssetTransport(service) }
    }
}

private final class IsolatedAssetTransport: LoomAssetWireTransport {
    let recoversItself = true
    private let service: () -> IsolatedService

    init(_ service: @escaping () -> IsolatedService) { self.service = service }

    func start(onDisconnect: @escaping () -> Void) {}
    func invalidate() {}

    func send(_ request: Data, completion: @escaping (Data?) -> Void) {
        guard let envelope = LoomAssetEnvelope.decode(request) else { return completion(nil) }
        service().submit(envelope.operation.isolatedID, payload: request, timeout: envelope.operation.totalSeconds) { result in
            switch result {
            case let .success(reply): completion(reply)
            case .failure(.overloaded):
                completion(LoomAssetWireMessage.encodeFailureReply(.busy, operation: envelope.operation, requestId: envelope.requestId, generation: envelope.generation))
            case .failure(.invalidReply), .failure(.protocolViolation): completion(Data())
            case .failure: completion(nil)
            }
        }
    }
}
