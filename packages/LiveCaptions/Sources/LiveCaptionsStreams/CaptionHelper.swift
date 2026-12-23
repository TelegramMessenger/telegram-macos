import Foundation
import LiveCaptionsContract
import PlatformServices

public final class CaptionHelper {
    public static let maximumSessions = 8

    private let loader: CaptionStreams.Loader
    private let lock = NSLock()
    private var sessions: [UInt64: CaptionHelperSession] = [:]

    public init(loader: @escaping CaptionStreams.Loader) { self.loader = loader }

    public func answer(_ request: IsolatedHelperRequest) -> Result<Data, IsolatedFailureCode> {
        guard let operation = CaptionOperation(request.operation), let call = CaptionCall(operation, request.payload) else { return .failure(.malformedInput) }
        guard let session = session(for: call) else {
            let reply = call.request == .release ? CaptionReply.accepted : .refused(operation == .beginLoad ? .busy : .modelMissing)
            return reply.encode().map { .success($0) } ?? .failure(.internalError)
        }
        let done = DispatchSemaphore(value: 0)
        var answer = Data()
        session.receive(call.request) {
            answer = $0
            done.signal()
        }
        done.wait()
        return .success(answer)
    }

    private func session(for call: CaptionCall) -> CaptionHelperSession? {
        lock.lock()
        defer { lock.unlock() }
        switch call.request {
        case .release: return sessions.removeValue(forKey: call.session)
        case .beginLoad where sessions[call.session] == nil && sessions.count < Self.maximumSessions:
            sessions[call.session] = CaptionHelperSession(streams: CaptionStreams(loader: loader))
        default: break
        }
        return sessions[call.session]
    }
}
