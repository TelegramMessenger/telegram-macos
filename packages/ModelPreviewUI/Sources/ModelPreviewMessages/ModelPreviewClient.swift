import Foundation
import ModelPreviewPolicy
import PlatformServices

public final class ModelPreviewClient {
    #if os(Linux) || os(Windows)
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
        let observation = PlatformBlockObservation { transfer.cancel() }
        let format = (fileExtension ?? file.pathExtension).lowercased()
        guard trust.allows(format), let ticket = admission.take() else {
            DispatchQueue.main.async { if !transfer.cancelled { completion(nil) } }
            return observation
        }
        let deadline = DispatchTime.now() + timeout
        queue.async { [self] in
            let payload = read(file, format: format, trust: trust, transfer: transfer, ticket: ticket, deadline: deadline)
            DispatchQueue.main.async {
                defer { ticket.finish() }
                if !transfer.cancelled { completion(payload) }
            }
        }
        return observation
    }

    private func read(_ file: URL, format: String, trust: ModelPreviewTrust, transfer: Transfer,
                      ticket: ModelPreviewAdmission.Ticket, deadline: DispatchTime) -> ModelPreviewPayload? {
        guard !transfer.cancelled, .now() < deadline,
              let input = Platform.current.regularFiles.readFile(file, maximumBytes: Int(trust.limits.maxFileSize)),
              let request = ModelPreviewRequest(trust: trust, format: format, count: input.bytes.count),
              !transfer.cancelled, .now() < deadline else { return nil }
        let channel = channels.open(ModelPreviewRequest.open, request.encoded, onMessage: { _ in }, onEnd: {})
        defer { channel.close() }
        guard transfer.attach(channel) else { return nil }
        func call(_ kind: UInt16, _ body: Data) -> Data? {
            let now = DispatchTime.now()
            guard now < deadline, !transfer.cancelled else { return nil }
            return channel.callAndWait(kind, body, timeout: Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9)
        }

        var pages = ModelPreviewPages(maximum: trust.maximumReplyBytes, ticket: ticket)
        for offset in stride(from: 0, to: request.count, by: ModelPreviewPages.size) {
            guard let reply = call(ModelPreviewRequest.upload, ModelPreviewPages.page(input.bytes, at: offset)) else { return nil }
            if request.count - offset > ModelPreviewPages.size {
                guard reply.isEmpty else { return nil }
            } else if !pages.append(reply) { return nil }
        }
        while pages.complete == nil {
            var writer = IsolatedWriter()
            writer.put(UInt32(pages.received))
            guard let reply = call(ModelPreviewRequest.download, writer.data), pages.append(reply) else { return nil }
        }
        guard let complete = pages.complete, !transfer.cancelled, .now() < deadline else { return nil }
        return try? ModelPreviewPayload.decode(complete, limits: trust.limits)
    }
}

private final class Transfer {
    private let lock = NSLock()
    private var channel: IsolatedChannel?
    private var isCancelled = false

    var cancelled: Bool { lock.withLock { isCancelled } }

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
