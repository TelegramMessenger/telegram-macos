import BoundedMemory
import Foundation
import MediaDecodeValidation
import MediaDecodeXPC

struct MediaDecodeAnswer {
    let reply: MediaDecodeReply
    let surface: MediaPlaneBuffer?

    init(_ reply: MediaDecodeReply, surface: MediaPlaneBuffer? = nil) { (self.reply, self.surface) = (reply, surface) }
    init(_ status: MediaDecodeReply.Status) { self.init(MediaDecodeReply(status)) }
}

protocol PortableMediaDecoder: AnyObject {
    func start(ignoreEditList: Bool) -> MediaDecodeAnswer
    func next() -> MediaDecodeAnswer
    func seek(_ value: Int64, timescale: Int32) -> Bool
    func close()
}

final class PortableMediaStream {
    static let contexts = CallbackContexts<PortableMediaStream>()
    private let lane = MediaDecodeParkingLane<MediaDecodeAnswer>()
    private let budget: MediaDecodeSurfaceBudget
    let size: Int64
    enum Kind {
        case playback(audio: Bool)
        case picture(Int, Int)
        case probe(timing: Bool, fragment: Bool)
    }

    let kind: Kind
    var audio: Bool {
        if case .playback(audio: true) = kind { return true }
        return false
    }
    var picture: (width: Int, height: Int)? {
        if case let .picture(width, height) = kind { return (width, height) }
        return nil
    }
    private(set) var isOpen = false
    private(set) var token: UInt = 0
    private var owner: UUID {
        func byte(_ index: UInt) -> UInt8 { UInt8(truncatingIfNeeded: token >> (8 * index)) }
        return UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, byte(7), byte(6), byte(5), byte(4), byte(3), byte(2), byte(1), byte(0)))
    }
    private(set) var decoder: PortableMediaDecoder?
    private(set) var (refused, mayFitLater) = (false, false)
    private let framesLock = NSLock()
    private var frames = Set<Int64>()
    private var lastFrame: Int64 = 0

    init(size: Int64, kind: Kind, budget: MediaDecodeSurfaceBudget) {
        self.size = size
        self.kind = kind
        self.budget = budget
    }

    func close() {
        lane.cancel()
        decoder?.close()
        decoder = nil
        Self.contexts.remove(token)
        budget.releaseWorking(owner: owner)
    }

    func open(ignoreEditList: Bool) -> MediaDecodeAnswer {
        token = Self.contexts.register(self)
        guard budget.reserveWorking(owner: owner, bytes: 4 << 20) else { return .init(.busy) }
        decoder = makeDecoder()
        return answer(lane.start { self.decoder?.start(ignoreEditList: ignoreEditList) ?? .init(.rejected) })
    }

    func read() -> MediaDecodeAnswer {
        guard framesLock.withLock({ frames.count }) < MediaDecodeCommand.maximumReleasedFrames else { return .init(.busy) }
        return answer(lane.start { self.decoder?.next() ?? .init(.rejected) })
    }

    func seek(_ value: Int64, timescale: Int32) -> MediaDecodeAnswer {
        answer(lane.start { .init(self.decoder?.seek(value, timescale: timescale) == true ? .sought : .rejected) })
    }

    func release(_ released: [Int64]) { framesLock.withLock { frames.subtract(released) } }

    func supply(offset: Int64, bytes: Data?) -> MediaDecodeAnswer { answer(lane.supply(offset: offset, bytes: bytes)) }

    private func answer(_ step: MediaDecodeParkingLane<MediaDecodeAnswer>.Step?) -> MediaDecodeAnswer {
        switch step {
        case let .finished(answer): return answer
        case let .parked(need, _): return .init(MediaDecodeReply(.waiting, need: need))
        case nil: return .init(.rejected)
        }
    }

    func input(_ offset: Int64, _ count: Int) -> Data? {
        let range = MediaDecodeNeed(offset: offset, count: count)
        return range.fits(size) ? lane.input(range, partial: nil) : nil
    }

    func reserve(_ bytes: Int64, atLeast minimum: Int64 = 0, output: Int64) -> Bool {
        guard bytes > 0, bytes <= 432 << 20, budget.resizeWorking(owner: owner, bytes: Int(max(minimum, bytes)), outputHeadroom: Int(output)) else {
            (refused, mayFitLater) = (true, bytes + output <= 432 << 20)
            return false
        }
        materialize()
        return true
    }

    func materialize() { budget.materializeWorking(owner: owner) }

    func opened(_ info: [Int64]) -> MediaDecodeAnswer {
        guard MediaDecodeInfo(wire: MediaDecodeWire.encode(info)) != nil else { return .init(.rejected) }
        isOpen = true
        return .init(MediaDecodeReply(.opened, info: info))
    }

    func show(_ surface: MediaPlaneBuffer, isFullRange: Bool, info: [Int64], pts: Int64, duration: Int64, timescale: Int32) -> MediaDecodeAnswer {
        guard Self.accepts(pts, duration, timescale) else { return .init(.rejected) }
        if let picture {
            guard let info = MediaDecodeInfo(wire: MediaDecodeWire.encode(info)) else { return .init(.rejected) }
            return surface.thumbnail(info, maximum: CGSize(width: picture.width, height: picture.height)) ?? .init(.rejected)
        }
        lastFrame += 1
        framesLock.withLock { _ = frames.insert(lastFrame) }
        return .init(MediaDecodeReply(.frame, values: [pts, duration, Int64(timescale), lastFrame, surface.color.matrix, surface.color.primaries,
                                                       surface.color.transfer, isFullRange ? 1 : 0, 0]), surface: surface)
    }

    static func accepts(_ pts: Int64, _ duration: Int64, _ timescale: Int32) -> Bool {
        MediaDecodeLimits.acceptsTime(value: pts, timescale: Int64(timescale)) && duration >= 0 && MediaDecodeLimits.acceptsTime(value: duration, timescale: Int64(timescale))
    }
}
