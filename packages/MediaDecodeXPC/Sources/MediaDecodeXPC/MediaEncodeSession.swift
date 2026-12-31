import Foundation
import PlatformServices

final class MediaEncodeSession {
    static let timeLimit: TimeInterval = 20
    private let service: IsolatedService
    private let isCancelled: (() -> Bool)?
    private let stream = Int64.random(in: 1 ... Int64.max)
    private let lock = NSLock()
    private var isLost = false
    private var lease: IsolatedLease?
    private(set) var header: Data?

    init?(_ format: MediaEncodeFormat, service: IsolatedService, isCancelled: (() -> Bool)? = nil) {
        (self.service, self.isCancelled) = (service, isCancelled)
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
        let payload = command.data, canWait = isCancelled != nil
        let result: Result<[MediaEncodePacket], MediaDecodeError> = MediaDecodeWait.result(until: .now() + Self.timeLimit, unless: isCancelled) { reply in
            guard !self.lock.withLock({ self.isLost }) else { return reply(.failure(.unavailable)) }
            self.service.submit(command.kind.id, payload: payload, timeout: Self.timeLimit) { [self] response in
                defer { withExtendedLifetime(self) {} }
                let answer = (try? response.get()).flatMap { MediaDecodeFrames(IsolatedMessage($0))?.reply }
                if answer?.status == .busy, case .encode(_, .pictures) = command { NotificationCenter.default.post(name: MediaDecodeClient.roomWanted, object: nil) }
                if let packets = answer?.packets { reply(.success(packets)) }
                else { reply(.failure(answer?.status == .busy && canWait ? .busy : .unavailable)) }
            }
        }
        guard let packets = try? result.get() else { lose(); return nil }
        return packets
    }
}
