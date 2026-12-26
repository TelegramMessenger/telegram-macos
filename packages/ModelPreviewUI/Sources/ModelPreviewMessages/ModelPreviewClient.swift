import Foundation
import ModelPreviewPolicy
import PlatformServices

public final class ModelPreviewClient {
    public enum Failure: Error { case unreadable, busy, cancelled, timeout, lost, refused }
    public typealias Consumer = (_ result: Result<Data, Failure>, _ release: @escaping () -> Void) -> Void

    #if os(Linux) || os(Android) || os(Windows)
    public static let shared = ModelPreviewClient { Platform.current.isolatedService(ModelPreviewRequest.helper) }
    #endif

    private let channels: IsolatedChannels
    private let queue = DispatchQueue(label: "org.telegram.modelpreview.pages", qos: .userInitiated)
    private let admission = ModelPreviewAdmission()
    private let timeout: TimeInterval

    package init(timeout: TimeInterval = 30, service: @escaping () -> IsolatedService) {
        self.timeout = timeout
        channels = IsolatedChannels(limits: ModelPreviewRequest.messages, service: service)
    }

    public func load(_ file: URL, fileExtension: String? = nil, trust: ModelPreviewTrust = .standard,
                     completion: @escaping (ModelPreviewPayload?) -> Void) -> PlatformObservation {
        let transfer = Transfer()
        load(file, format: fileExtension ?? file.pathExtension, trust: trust, deadline: nil, transfer: transfer) { result, release in
            let payload = (try? result.get()).flatMap { try? ModelPreviewPayload.decode($0, limits: trust.limits) }
            DispatchQueue.main.async {
                defer { release() }
                if !transfer.cancelled { completion(payload) }
            }
        }
        return PlatformBlockObservation { transfer.cancel() }
    }

    public func loadEncoded(_ file: URL, fileExtension: String, trust: ModelPreviewTrust = .standard, deadline: DispatchTime? = nil,
                            consume: @escaping Consumer) -> PlatformObservation {
        let transfer = Transfer()
        load(file, format: fileExtension, trust: trust, deadline: deadline, transfer: transfer, consume: consume)
        return PlatformBlockObservation { transfer.cancel() }
    }

    private func load(_ file: URL, format: String, trust: ModelPreviewTrust, deadline: DispatchTime?, transfer: Transfer, consume: @escaping Consumer) {
        let format = format.lowercased()
        guard trust.allows(format) else { return consume(.failure(.unreadable), {}) }
        guard let ticket = admission.take() else { return consume(.failure(.busy), {}) }
        let deadline = deadline ?? .now() + timeout
        queue.async { [self] in
            let data = read(file, format: format, trust: trust, transfer: transfer, ticket: ticket, deadline: deadline)
            consume(data.mapError { $0 == .refused ? transfer.reason(deadline: deadline) : $0 }, ticket.finish)
        }
    }

    private func read(_ file: URL, format: String, trust: ModelPreviewTrust, transfer: Transfer,
                      ticket: ModelPreviewAdmission.Ticket, deadline: DispatchTime) -> Result<Data, Failure> {
        guard !transfer.cancelled, .now() < deadline else { return .failure(.refused) }
        guard let input = Platform.current.regularFiles.readFile(file, maximumBytes: Int(trust.limits.maxFileSize)),
              let request = ModelPreviewRequest(trust: trust, format: format, count: input.bytes.count) else { return .failure(.unreadable) }
        guard !transfer.cancelled, .now() < deadline else { return .failure(.refused) }
        let channel = channels.open(ModelPreviewRequest.open, request.encoded, onMessage: { _ in }, onEnd: {})
        defer { channel.close() }
        guard transfer.attach(channel) else { return .failure(.refused) }
        func call(_ kind: UInt16, _ body: Data) -> Data? {
            let now = DispatchTime.now()
            guard now < deadline, !transfer.cancelled else { return nil }
            return channel.callAndWait(kind, body, timeout: Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9)
        }

        var pages = ModelPreviewPages(maximum: trust.maximumReplyBytes, ticket: ticket)
        for offset in stride(from: 0, to: request.count, by: ModelPreviewPages.size) {
            guard let reply = call(ModelPreviewRequest.upload, ModelPreviewPages.page(input.bytes, at: offset)) else { return .failure(.refused) }
            if request.count - offset > ModelPreviewPages.size {
                guard reply.isEmpty else { return .failure(.refused) }
            } else if !pages.append(reply) { return .failure(.refused) }
        }
        while pages.complete == nil {
            var writer = IsolatedWriter()
            writer.put(UInt32(pages.received))
            guard let reply = call(ModelPreviewRequest.download, writer.data), pages.append(reply) else { return .failure(.refused) }
        }
        guard let complete = pages.complete, !transfer.cancelled, .now() < deadline else { return .failure(.refused) }
        return .success(complete)
    }
}

private final class Transfer {
    private let lock = NSLock()
    private var channel: IsolatedChannel?
    private var isCancelled = false

    var cancelled: Bool { lock.withLock { isCancelled } }

    func reason(deadline: DispatchTime) -> ModelPreviewClient.Failure {
        lock.withLock { isCancelled ? .cancelled : .now() >= deadline ? .timeout : channel?.hasLostService == true ? .lost : .refused }
    }

    func attach(_ channel: IsolatedChannel) -> Bool {
        lock.withLock {
            guard !isCancelled else { return false }
            self.channel = channel
            return true
        }
    }

    func cancel() {
        let current = lock.withLock { () -> IsolatedChannel? in
            isCancelled = true
            return channel
        }
        current?.close()
    }
}
