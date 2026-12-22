import Foundation
import PlatformServices

public final class PlaybackSession {
    public typealias Source = (_ range: Range<Int64>, _ completion: @escaping (Data?) -> Void) -> Void

    private static let maximumRounds = 400
    private static let lock = NSLock()
    private static var last: Int64 = 0

    private let service: IsolatedService
    private let size: Int64
    private let edge: Int
    private let rate: Int
    private let source: Source
    private var id = PlaybackSession.next()
    private var reopened = false
    private var closed = false
    public private(set) var info: PlaybackInfo?

    public init(size: Int64, edge: Int, rate: Int, service: IsolatedService = Platform.current.isolatedService(.mediaPlayback), source: @escaping Source) {
        self.size = size
        self.edge = min(max(1, edge), PlaybackRequest.maximumEdge)
        self.rate = min(max(1, rate), 60)
        self.service = service
        self.source = source
    }

    deinit { close() }

    private static func next() -> Int64 {
        lock.withLock {
            last += 1
            return last
        }
    }

    public static func file(_ path: String) -> Source {
        { range, completion in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let file = FileHandle(forReadingAtPath: path) else { return completion(nil) }
                defer { try? file.close() }
                do {
                    try file.seek(toOffset: UInt64(range.lowerBound))
                    completion(try file.read(upToCount: Int(range.upperBound - range.lowerBound)))
                } catch {
                    completion(nil)
                }
            }
        }
    }

    public func open(_ completion: @escaping (PlaybackInfo?) -> Void) {
        ask(.open, { PlaybackRequest(.open, $0, [self.size], [Int32(self.edge), Int32(self.rate)]) }) { [weak self] reader in
            guard let self else { return completion(nil) }
            self.info = reader.flatMap { PlaybackInfo($0, edge: self.edge) }
            completion(self.info)
        }
    }

    public func frames(from: Int64, count: Int, _ completion: @escaping ((frames: [PlaybackFrame], ended: Bool)?) -> Void) {
        ask(.frames, { PlaybackRequest(.frames, $0, [from], [Int32(count)]) }) { [weak self] reader in completion(reader.flatMap { self?.info?.frames($0) }) }
    }

    public func sound(from: Int64, count: Int, _ completion: @escaping (PlaybackSound?) -> Void) {
        ask(.sound, { PlaybackRequest(.sound, $0, [from], [Int32(count)]) }) { completion($0.flatMap { PlaybackSound($0) }) }
    }

    public func close() {
        guard !closed else { return }
        closed = true
        service.submit(.mediaPlayback, payload: PlaybackRequest(.close, id).body, timeout: 10) { _ in }
    }

    private func ask(_ command: PlaybackRequest.Command, _ request: @escaping (Int64) -> PlaybackRequest, rounds: Int = 0, _ completion: @escaping (PlaybackReader?) -> Void) {
        guard !closed, rounds < Self.maximumRounds else { return completion(nil) }
        let id = id, sent = command == .open && rounds > 0 ? PlaybackRequest(.info, id) : request(id)
        submit(sent) { [weak self] reply in
            guard let self, !self.closed else { return completion(nil) }
            switch reply {
            case let .success(.done(reader)):
                self.reopened = false
                completion(reader)
            case let .success(.missing(range)):
                guard range.upperBound <= self.size else { return completion(nil) }
                self.source(range) { [weak self] data in
                    DispatchQueue.main.async {
                        guard let self, let data, data.count == range.count else { return completion(nil) }
                        self.submit(PlaybackRequest(.provide, id, [range.lowerBound], bytes: data)) { [weak self] _ in
                            guard let self else { return completion(nil) }
                            self.ask(command, request, rounds: rounds + 1, completion)
                        }
                    }
                }
            case .failure:
                guard command != .open, !self.reopened, self.id == id || self.info != nil else { return completion(nil) }
                self.reopened = true
                self.service.submit(.mediaPlayback, payload: PlaybackRequest(.close, id).body, timeout: 10) { _ in }
                self.id = Self.next()
                self.open { [weak self] info in
                    guard let self, info != nil else { return completion(nil) }
                    self.reopened = true
                    self.ask(command, request, rounds: rounds + 1, completion)
                }
            }
        }
    }

    private func submit(_ request: PlaybackRequest, _ completion: @escaping (Result<PlaybackReply, IsolatedServiceError>) -> Void) {
        service.submit(.mediaPlayback, payload: request.body, timeout: 20) { result in
            let reply = result.flatMap { PlaybackReply($0).map { .success($0) } ?? .failure(.invalidReply) }
            DispatchQueue.main.async { completion(reply) }
        }
    }
}
