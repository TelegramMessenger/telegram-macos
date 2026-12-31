import Foundation
import PlatformServices

final class MediaEncodeSession {
    private static let timeLimit: TimeInterval = 20
    private let service: IsolatedService
    private let client: MediaDecodeClient
    private let isCancelled: (() -> Bool)?
    private let stream = Int64.random(in: 1 ... Int64.max)
    private let lock = NSLock()
    private var isLost = false
    private var lease: IsolatedLease?
    private(set) var header: Data?

    init?(_ format: MediaEncodeFormat, service: IsolatedService, client: MediaDecodeClient = .shared, isCancelled: (() -> Bool)? = nil) {
        (self.service, self.client, self.isCancelled) = (service, client, isCancelled)
        lease = service.lease { [weak self] in self?.lose() }
        guard let packets = ask(.encode(stream: stream, format)) else { return nil }
        header = packets.first?.data
    }

    deinit {
        let command = MediaDecodeCommand.close(stream: stream)
        service.submit(command.kind.id, payload: command.data, timeout: Self.timeLimit) { _ in }
    }

    func write(_ bytes: Data, time: Int64 = 0) -> [MediaEncodePacket]? { ask(.write(stream: stream, time: time, bytes: bytes)) }

    func finish() -> [MediaEncodePacket]? { ask(.finish(stream: stream)) }

    private func lose() { lock.withLock { isLost = true } }

    private func ask(_ command: MediaDecodeCommand) -> [MediaEncodePacket]? {
        let payload = command.data
        let result: Result<[MediaEncodePacket], MediaDecodeError> = MediaDecodeWait.result(until: PlatformClock.now + Self.timeLimit, unless: isCancelled) { reply in
            guard !self.lock.withLock({ self.isLost }) else { return reply(.failure(.unavailable)) }
            self.service.submit(command.kind.id, payload: payload, timeout: Self.timeLimit) { response in
                let answer = (try? response.get()).flatMap { MediaDecodeFrames(IsolatedMessage($0))?.reply }, waits = answer?.status == .busy && self.isCancelled != nil
                if waits, answer?.needsRoom == true { self.client.makeRoomForEncoder() }
                reply(answer?.packets.map(Result.success) ?? .failure(waits ? .busy : .unavailable))
            }
        }
        if case .failure = result { lose() }
        return try? result.get()
    }
}
