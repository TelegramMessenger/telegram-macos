import Foundation

public final class IsolatedRequestControl {
    private let lock = NSLock()
    private var cancelled = false
    private var onCancel: (() -> Void)?
    private var onReport: ((Double) -> Void)?

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func whenCancelled(_ action: (() -> Void)?) {
        let isCancelled = lock.withLock { () -> Bool in
            onCancel = action
            return cancelled
        }
        if isCancelled { action?() }
    }

    public func report(_ fraction: Double) { lock.withLock { onReport?(fraction) } }

    func cancel() {
        lock.withLock { () -> (() -> Void)? in
            cancelled = true
            return onCancel
        }?()
    }

    func reporting(to action: ((Double) -> Void)?) { lock.withLock { onReport = action } }
}

public struct IsolatedHelperRequest {
    public let id: UInt64
    public let operation: IsolatedOperationID
    public let payload: Data
    public let timeLimit: TimeInterval
    public var attachments = IsolatedAttachments()
    public let control = IsolatedRequestControl()

    public var message: IsolatedMessage { IsolatedMessage(payload, attachments: attachments) }
}

public struct IsolatedHelperSession {
    public enum Event {
        case start
        case request(IsolatedHelperRequest)
        case cancel(UInt64)
        case respond(IsolatedMessage)
        case message(IsolatedMessage)
    }

    private enum Phase {
        case idle, starting, ready
    }

    private let helper: IsolatedHelper
    private var phase = Phase.idle
    private var generation: UInt64 = 0
    private var active: [UInt64: IsolatedHelperRequest] = [:]
    private var lastID: UInt64 = 0
    private var decoder = IsolatedFrameDecoder()

    public init(helper: IsolatedHelper) { self.helper = helper }

    public mutating func receive(_ bytes: Data, attachments: IsolatedAttachments = IsolatedAttachments()) throws -> [Event] {
        decoder.append(IsolatedMessage(bytes, attachments: attachments))
        var events: [Event] = []
        while let frame = try nextFrame() {
            let header = frame.header
            switch header.kind {
            case .start:
                phase = .starting
                generation = header.generation
                events.append(.start)
            case .request:
                let request = IsolatedHelperRequest(id: header.requestID, operation: header.operation, payload: frame.payload,
                                                    timeLimit: TimeInterval(header.detail) / 1000, attachments: frame.attachments)
                active[request.id] = request
                lastID = request.id
                if helper.operations[request.operation]?.accepts(request: request.message) == true {
                    events.append(.request(request))
                } else if let refusal = fail(.malformedInput, to: request.id) {
                    events.append(.respond(refusal))
                }
            case .cancel:
                if active[header.requestID] != nil { events.append(.cancel(header.requestID)) }
            case .message:
                guard helper.messages?.accepts(frame.message, fromHelper: false) == true else { throw IsolatedFrameError.unexpectedFrame }
                events.append(.message(frame.message))
            case .ready, .reply, .failure, .progress:
                throw IsolatedFrameError.unexpectedFrame
            }
        }
        return events
    }

    public func finish() throws { try decoder.finish() }

    public mutating func ready() -> IsolatedMessage? {
        guard case .starting = phase else { return nil }
        phase = .ready
        return IsolatedMessage(IsolatedFrame(IsolatedFrame.Header(kind: .ready, generation: generation)).encoded)
    }

    public func post(_ message: IsolatedMessage) -> IsolatedMessage? {
        guard case .ready = phase, helper.messages?.accepts(message, fromHelper: true) == true else { return nil }
        return IsolatedMessage(IsolatedFrame(IsolatedFrame.Header(kind: .message, generation: generation), payload: message.data).encoded, attachments: message.attachments)
    }

    public mutating func reply(_ message: IsolatedMessage, to id: UInt64) -> IsolatedMessage? {
        guard let request = active[id] else { return nil }
        guard helper.accepts(reply: message, to: request) else { return fail(.internalError, to: id) }
        return answer(request, .reply, message: message)
    }

    mutating func uncheckedReply(_ message: IsolatedMessage, to id: UInt64) -> IsolatedFrame? {
        active[id].map { frame($0, .reply, message: message) }
    }

    func progress(_ fraction: Double, of id: UInt64) -> IsolatedMessage? {
        guard let request = active[id], helper.operations[request.operation]?.reportsProgress == true, fraction >= 0, fraction <= 1 else { return nil }
        let detail = UInt32(fraction * Double(IsolatedFrame.progressScale))
        return IsolatedMessage(IsolatedFrame(IsolatedFrame.Header(kind: .progress, generation: generation, requestID: id, operation: request.operation, detail: detail)).encoded)
    }

    public mutating func fail(_ code: IsolatedFailureCode, to id: UInt64) -> IsolatedMessage? {
        guard let request = active[id] else { return nil }
        return answer(request, .failure, detail: code.rawValue)
    }

    private mutating func answer(_ request: IsolatedHelperRequest, _ kind: IsolatedFrame.Kind, detail: UInt32 = 0,
                                 message: IsolatedMessage = IsolatedMessage(Data())) -> IsolatedMessage {
        frame(request, kind, detail: detail, message: message).encodedMessage
    }

    private mutating func frame(_ request: IsolatedHelperRequest, _ kind: IsolatedFrame.Kind, detail: UInt32 = 0, message: IsolatedMessage) -> IsolatedFrame {
        active[request.id] = nil
        var frame = IsolatedFrame(IsolatedFrame.Header(kind: kind, generation: generation, requestID: request.id, operation: request.operation, detail: detail), payload: message.data)
        frame.attachments = message.attachments
        return frame
    }

    private mutating func nextFrame() throws -> IsolatedFrame? {
        let phase = self.phase, generation = self.generation, isBusy = active.count >= helper.maximumConcurrentRequests + helper.maximumWaitingRequests, lastID = self.lastID, operations = helper.operations, messages = helper.messages
        return try decoder.next { header in
            switch (header.kind, phase) {
            case (.start, .idle): return
            case (.request, .ready):
                guard header.generation == generation, !isBusy, header.requestID > lastID,
                      let operation = operations[header.operation] else { throw IsolatedFrameError.unexpectedFrame }
                guard header.payloadBytes <= operation.maximumRequestBytes else { throw IsolatedFrameError.excessLength }
            case (.message, .ready):
                guard header.generation == generation, let messages else { throw IsolatedFrameError.unexpectedFrame }
                guard header.payloadBytes <= messages.maximumBytes else { throw IsolatedFrameError.excessLength }
            case (.cancel, .ready):
                guard header.generation == generation, header.requestID <= lastID else { throw IsolatedFrameError.unexpectedFrame }
            default: throw IsolatedFrameError.unexpectedFrame
            }
        }
    }
}
