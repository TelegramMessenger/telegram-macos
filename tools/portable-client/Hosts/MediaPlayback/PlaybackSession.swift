import Foundation
import PlatformServices

public final class PlaybackSession {
    public typealias Source = (_ range: Range<Int64>, _ completion: @escaping (Data?) -> Void) -> Void

    private static let maximumRounds = 400

    private let service: IsolatedService
    private let size: Int64
    private let edge: Int, rate: Int
    private let source: Source
    private var id: Int64 = 0
    private var lease: IsolatedLease?
    private var waiting: [(PlaybackInfo?) -> Void]?
    private var reads: [UUID: (Data?) -> Void] = [:]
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
        guard !closed else { return completion(nil) }
        if waiting != nil { waiting?.append(completion); return }
        waiting = [completion]
        startDecoder(retried: false)
    }

    private func startDecoder(retried: Bool) {
        releaseDecoder()
        id = Int64.random(in: 1 ... .max)
        lease = service.lease { [weak self, id] in
            DispatchQueue.main.async { if self?.id == id { self?.lease = nil } }
        }
        ask({ [size, edge, rate] in PlaybackRequest(.open, $0, [size], [Int32(edge), Int32(rate)]) }, retried: retried) { [weak self, id] reader in
            guard let self, !self.closed, self.id == id else { return }
            self.info = reader.flatMap { PlaybackInfo($0, edge: self.edge) }
            if self.info == nil { self.releaseDecoder() }
            self.finishOpen(self.info)
        }
    }

    public func frames(from: Int64, count: Int, _ completion: @escaping ((frames: [PlaybackFrame], ended: Bool)?) -> Void) {
        ask({ PlaybackRequest(.frames, $0, [from], [Int32(count)]) }) { [weak self] reader in completion(reader.flatMap { self?.info?.frames($0) }) }
    }

    public func sound(from: Int64, count: Int, _ completion: @escaping (PlaybackSound?) -> Void) {
        ask({ PlaybackRequest(.sound, $0, [from], [Int32(count)]) }) { completion($0.flatMap { PlaybackSound($0) }) }
    }

    public func close() {
        closed = true
        releaseDecoder()
        finishOpen(nil)
        let pending = reads.values
        reads.removeAll()
        pending.forEach { $0(nil) }
    }

    private func finishOpen(_ result: PlaybackInfo?) {
        let pending = waiting
        waiting = nil
        pending?.forEach { $0(closed ? nil : result) }
    }

    private func releaseDecoder() {
        guard id != 0 else { return }
        service.submit(.mediaPlayback, payload: PlaybackRequest(.close, id).body, timeout: 10) { _ in }
        id = 0
        lease = nil
    }

    private func ask(_ request: @escaping (Int64) -> PlaybackRequest, rounds: Int = 0, retried: Bool = false,
                     provide: PlaybackRequest? = nil, _ completion: @escaping (PlaybackReader?) -> Void) {
        guard !closed else { return completion(nil) }
        let id = id, original = request(id), opening = original.command == .open
        guard rounds < (opening ? min(4096, Self.maximumRounds + Int(size >> 18)) : Self.maximumRounds) else { return completion(nil) }
        let resume: (PlaybackInfo?) -> Void = { [weak self] info in
            guard let self, info != nil else { return completion(nil) }
            self.ask(request, rounds: rounds + 1, retried: true, completion)
        }
        if !opening, waiting != nil { waiting?.append(resume); return }
        let recover = { [weak self] in
            guard let self, !self.closed, !retried else { return completion(nil) }
            if !opening {
                if self.waiting != nil { self.waiting?.append(resume); return }
                guard self.id == id else { return resume(self.info) }
                self.waiting = [resume]
            }
            self.startDecoder(retried: true)
        }
        let sent = provide ?? (opening && rounds > 0 ? PlaybackRequest(.info, id) : original)
        submit(sent) { [weak self, providing = provide != nil] reply in
            guard let self, !self.closed else { return completion(nil) }
            if opening, case .failure = reply { return completion(nil) }
            guard self.id == id, self.lease != nil else { return recover() }
            switch reply {
            case let .success(.done(reader)):
                guard providing else { return completion(reader) }
                guard reader.rest.isEmpty else { return completion(nil) }
                self.ask(request, rounds: rounds + 1, retried: retried, completion)
            case let .success(.missing(range)):
                guard !providing, range.upperBound <= self.size else { return completion(nil) }
                let token = UUID()
                self.reads[token] = { [weak self] data in
                    guard let self, !self.closed else { return completion(nil) }
                    guard self.id == id, self.lease != nil else { return recover() }
                    guard let data, data.count == range.count else { return completion(nil) }
                    let bytes = PlaybackRequest(.provide, id, [range.lowerBound], bytes: data)
                    self.ask(request, rounds: rounds, retried: retried, provide: bytes, completion)
                }
                self.source(range) { [weak self] data in
                    DispatchQueue.main.async { self?.reads.removeValue(forKey: token)?(data) }
                }
            case .failure: recover()
            }
        }
    }

    private func submit(_ request: PlaybackRequest, _ completion: @escaping (Result<PlaybackReply, IsolatedServiceError>) -> Void) {
        guard lease != nil else { return completion(.failure(.connectionLost)) }
        service.submit(.mediaPlayback, payload: request.body, timeout: 20) { result in
            let reply = result.flatMap { PlaybackReply($0).map { .success($0) } ?? .failure(.invalidReply) }
            DispatchQueue.main.async { completion(reply) }
        }
    }
}
