import Foundation
import LoomCore
import PlatformServices

enum AIDuckStyle: String {
    case blue
    case clear
    case yellow
}

struct AIDuckFrameRequest: Equatable {
    var pose: String
    var style: AIDuckStyle
    var sample: Double
    var dim: Float = 0
    var look = SIMD2<Float>(0, 0)
    var adds: [String: Float] = [:]
    var tag = ""

    var wireStyle: UInt8 {
        switch style {
        case .blue:
            return 0
        case .clear:
            return 1
        case .yellow:
            return 2
        }
    }

    func wire(sequence: UInt32, slot: Int, width: Int, height: Int) -> DuckWire.Render {
        let sorted = adds.sorted { $0.key < $1.key }.map { DuckWire.Add(name: $0.key, value: $0.value) }
        return DuckWire.Render(sequence: sequence, slot: slot, width: width, height: height, style: wireStyle, pose: pose, sample: sample, dim: dim, lookX: look.x, lookY: look.y, adds: sorted)
    }
}

struct AIDuckRemoteFrame {
    let request: AIDuckFrameRequest
    let image: LoomPixelImage?
    let beak: SIMD2<Float>?
}

struct AIDuckPixels {
    let premultipliedBGRA: Data
    let width: Int
    let height: Int
    let space: DuckWire.ColorSpace
}

struct AIDuckRemoteEndpoint {
    var socketPath: () -> String
    var isTrusted: (Int32) -> Bool
    var watch: (String, @escaping () -> Void) -> (() -> Void)?
    var makeImage: (AIDuckPixels, LoomColorSpace?) -> LoomPixelImage?
    var isSharedMemory: (Int32, Int) -> Bool = {
        Platform.current.regularFiles.isSharedMemory($0, size: $1 ... $1 + DuckWire.maximumSlotPadding)
    }
}

struct AIDuckRemotePipeline {
    struct Flight: Equatable {
        let sequence: UInt32
        let slot: Int
        let request: AIDuckFrameRequest
    }

    enum Outcome: Equatable {
        case show(AIDuckFrameRequest)
        case stale(AIDuckFrameRequest)
        case unknown
    }

    let slots: Int
    let maxInFlight: Int
    private(set) var pending: AIDuckFrameRequest?
    private(set) var inFlight: [Flight] = []
    private(set) var nextSequence: UInt32 = 1
    private(set) var delivered: UInt32 = 0

    init(slots: Int, maxInFlight: Int) {
        self.slots = max(1, slots)
        self.maxInFlight = max(1, min(maxInFlight, slots))
    }

    mutating func submit(_ request: AIDuckFrameRequest) {
        pending = request
    }

    mutating func dropPending() {
        pending = nil
    }

    mutating func next() -> Flight? {
        guard let request = pending, inFlight.count < maxInFlight, let slot = (0 ..< slots).first(where: { slot in !inFlight.contains { $0.slot == slot } }) else {
            return nil
        }
        let flight = Flight(sequence: nextSequence, slot: slot, request: request)
        nextSequence = nextSequence == UInt32.max ? 1 : nextSequence + 1
        pending = nil
        inFlight.append(flight)
        return flight
    }

    mutating func complete(sequence: UInt32, slot: Int) -> Outcome {
        guard let index = inFlight.firstIndex(where: { $0.sequence == sequence && $0.slot == slot }) else {
            return .unknown
        }
        let flight = inFlight.remove(at: index)
        guard sequence > delivered else {
            return .stale(flight.request)
        }
        delivered = sequence
        return .show(flight.request)
    }

    mutating func reset() {
        if pending == nil, let newest = inFlight.max(by: { $0.sequence < $1.sequence }) {
            pending = newest.request
        }
        inFlight = []
    }
}

final class AIDuckRemote {
    struct Configuration: Equatable {
        var width: Int
        var height: Int
        var space: DuckWire.ColorSpace
        var target: LoomColorSpace?

        static func == (lhs: Configuration, rhs: Configuration) -> Bool {
            return lhs.width == rhs.width && lhs.height == rhs.height && lhs.space == rhs.space
        }
    }

    enum Phase: Equatable {
        case idle
        case ready
        case waiting
        case refused
        case unusable
    }

    enum Event: Equatable {
        case drawing
        case unavailable
    }

    static var log: ((String) -> Void)?
    static let idleClose: TimeInterval = 20
    static let firstRetry: TimeInterval = 0.25
    static let longestRetry: TimeInterval = 30
    static let refusedRetry: TimeInterval = 120
    static let stallTimeout: TimeInterval = 2
    static let firstHold: TimeInterval = 1
    static let longestHold: TimeInterval = 30
    static let beakReach: Float = 4

    var onFrame: ((AIDuckRemoteFrame) -> Void)?
    var onEvent: ((Event) -> Void)?

    private let queue: DispatchQueue
    private let endpoint: AIDuckRemoteEndpoint
    private let deliver: (@escaping () -> Void) -> Void
    private let now: () -> TimeInterval
    private var pipeline: AIDuckRemotePipeline
    private var configuration: Configuration?
    private var connection: AIDuckConnection?
    private var phase: Phase = .idle
    private var failures = 0
    private var retry: DispatchWorkItem?
    private var idle: DispatchWorkItem?
    private var stall: DispatchWorkItem?
    private var resume: DispatchWorkItem?
    private var stopWatching: (() -> Void)?
    private var lastRequest: TimeInterval = 0
    private var sentAt: [UInt32: TimeInterval] = [:]
    private var holdUntil: TimeInterval = 0
    private var holds = 0
    private var connects = 0
    private var stalls = 0
    private var loggedRefusal = false
    private var reported: Event?

    init(slots: Int = 3, maxInFlight: Int = 2, endpoint: AIDuckRemoteEndpoint, queue: DispatchQueue = DispatchQueue(label: "ai-duck-remote", qos: .userInteractive), deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.pipeline = AIDuckRemotePipeline(slots: min(slots, DuckWire.maximumSlots), maxInFlight: maxInFlight)
        self.endpoint = endpoint
        self.queue = queue
        self.deliver = deliver
        self.now = now
    }

    deinit {
        retry?.cancel()
        idle?.cancel()
        stall?.cancel()
        resume?.cancel()
        stopWatching?()
        connection?.release()
    }

    static func saneBeak(_ beak: SIMD2<Float>?) -> SIMD2<Float>? {
        guard let beak, beak.x.isFinite, beak.y.isFinite, abs(beak.x) <= beakReach, abs(beak.y) <= beakReach else {
            return nil
        }
        return beak
    }

    func request(_ frame: AIDuckFrameRequest, configuration: Configuration) {
        queue.async { [weak self] in
            self?.enqueue(frame, configuration: configuration)
        }
    }

    func cancelPending() {
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.pipeline.dropPending()
            self.armIdle()
        }
    }

    func close() {
        queue.async { [weak self] in
            self?.shutDown()
        }
    }

    var state: (phase: Phase, connects: Int, inFlight: Int, pending: Bool, watching: Bool, stalls: Int, held: Bool) {
        return queue.sync { (phase, connects, pipeline.inFlight.count, pipeline.pending != nil, stopWatching != nil, stalls, now() < holdUntil) }
    }

    private func report(_ event: Event) {
        guard event != reported else {
            return
        }
        reported = event
        deliver { [weak self] in
            self?.onEvent?(event)
        }
    }

    private func enqueue(_ frame: AIDuckFrameRequest, configuration: Configuration) {
        lastRequest = now()
        pipeline.submit(frame)
        if configuration != self.configuration, connection != nil {
            disconnect()
            phase = .idle
        }
        self.configuration = configuration
        armIdle()
        switch phase {
        case .ready:
            pump()
        case .idle:
            connect()
        case .waiting, .refused, .unusable:
            break
        }
    }

    private var wanted: Bool {
        return pipeline.pending != nil || !pipeline.inFlight.isEmpty || now() - lastRequest < AIDuckRemote.idleClose
    }

    private func armIdle() {
        idle?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.idle = nil
            if self.wanted {
                self.armIdle()
            } else {
                self.shutDown()
            }
        }
        idle = item
        let wait = max(0.05, lastRequest + AIDuckRemote.idleClose - now())
        queue.asyncAfter(deadline: .now() + wait, execute: item)
    }

    private func shutDown() {
        retry?.cancel()
        retry = nil
        idle?.cancel()
        idle = nil
        resume?.cancel()
        resume = nil
        stopWatching?()
        stopWatching = nil
        if connection != nil {
            disconnect()
        }
        pipeline.dropPending()
        if phase != .unusable {
            phase = .idle
        }
        failures = 0
    }

    private func connect() {
        guard let configuration, wanted, phase != .unusable else {
            if phase != .unusable {
                phase = .idle
            }
            return
        }
        retry?.cancel()
        retry = nil
        let path = endpoint.socketPath()
        guard !path.isEmpty, path.utf8.count < AIDuckConnection.pathCapacity else {
            unusable("the socket path can't be used: \(path)")
            return
        }
        guard AIDuckConnection.isSocket(path) else {
            wait(path: path, refused: false)
            return
        }
        connects += 1
        switch AIDuckConnection.open(path: path, configuration: configuration, slots: pipeline.slots, endpoint: endpoint) {
        case let .success(connection):
            self.connection = connection
            let source = DispatchSource.makeReadSource(fileDescriptor: connection.fd, queue: queue)
            source.setEventHandler { [weak self, weak connection] in
                guard let self, let connection else {
                    return
                }
                self.read(connection)
            }
            connection.source = source
            source.resume()
            phase = .ready
            failures = 0
            loggedRefusal = false
            stopWatching?()
            stopWatching = nil
            pump()
        case let .failure(reason):
            if !loggedRefusal {
                loggedRefusal = true
                AIDuckRemote.log?("duck renderer unavailable at \(path): \(reason.text)")
            }
            if reason.isPermanent {
                unusable(reason.text)
            } else {
                wait(path: path, refused: reason.isRefusal)
            }
        }
    }

    private func unusable(_ reason: String) {
        AIDuckRemote.log?("duck renderer won't be used: \(reason)")
        phase = .unusable
        retry?.cancel()
        retry = nil
        stopWatching?()
        stopWatching = nil
        report(.unavailable)
    }

    private func wait(path: String, refused: Bool) {
        failures += 1
        phase = refused ? .refused : .waiting
        report(.unavailable)
        let delay = refused ? AIDuckRemote.refusedRetry : min(AIDuckRemote.firstRetry * pow(2, Double(min(failures - 1, 16))), AIDuckRemote.longestRetry)
        let item = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.retry = nil
            guard self.phase == .waiting || self.phase == .refused else {
                return
            }
            if self.wanted {
                self.connect()
            } else {
                self.shutDown()
            }
        }
        retry = item
        queue.asyncAfter(deadline: .now() + delay, execute: item)
        if stopWatching == nil, !path.isEmpty {
            let queue = self.queue
            stopWatching = endpoint.watch(path) { [weak self] in
                queue.async {
                    guard let self, self.phase == .waiting, self.wanted else {
                        return
                    }
                    guard AIDuckConnection.isSocket(path) else {
                        return
                    }
                    self.connect()
                }
            }
        }
    }

    private func pump() {
        guard let connection, let configuration else {
            return
        }
        let current = now()
        if current < holdUntil {
            if resume == nil, pipeline.pending != nil {
                let item = DispatchWorkItem { [weak self] in
                    self?.resume = nil
                    self?.pump()
                }
                resume = item
                queue.asyncAfter(deadline: .now() + (holdUntil - current), execute: item)
            }
            return
        }
        while let flight = pipeline.next() {
            let message = DuckWire.encode(.render(flight.request.wire(sequence: flight.sequence, slot: flight.slot, width: configuration.width, height: configuration.height)))
            guard DuckWire.send(connection.fd, message) else {
                lost()
                return
            }
            sentAt[flight.sequence] = current
        }
        armStall()
    }

    private func armStall() {
        stall?.cancel()
        stall = nil
        guard let oldest = pipeline.inFlight.compactMap({ sentAt[$0.sequence] }).min() else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.stall = nil
            guard let first = self.pipeline.inFlight.compactMap({ self.sentAt[$0.sequence] }).min(), self.now() - first >= AIDuckRemote.stallTimeout else {
                self.armStall()
                return
            }
            self.stalls += 1
            AIDuckRemote.log?("duck renderer stalled for \(AIDuckRemote.stallTimeout) s; reconnecting")
            self.lost()
        }
        stall = item
        queue.asyncAfter(deadline: .now() + max(0.01, oldest + AIDuckRemote.stallTimeout - now()), execute: item)
    }

    private func read(_ connection: AIDuckConnection) {
        guard connection === self.connection else {
            return
        }
        guard connection.receive() else {
            lost()
            return
        }
        while let message = connection.framer.next() {
            guard case let .rendered(reply) = message else {
                lost()
                return
            }
            handle(reply, connection: connection)
            guard connection === self.connection else {
                return
            }
        }
        if connection.framer.broken {
            lost()
            return
        }
        pump()
    }

    private func handle(_ reply: DuckWire.Rendered, connection: AIDuckConnection) {
        let outcome = pipeline.complete(sequence: reply.sequence, slot: reply.slot)
        if outcome != .unknown {
            sentAt[reply.sequence] = nil
            armStall()
        }
        guard case let .show(request) = outcome else {
            return
        }
        var image: LoomPixelImage?
        switch reply.status {
        case .ok:
            holds = 0
            holdUntil = 0
            let space: DuckWire.ColorSpace = reply.converted && connection.welcome.converts ? configuration?.space ?? .sRGB : .sRGB
            image = connection.copyPixels(reply, space: space).flatMap { endpoint.makeImage($0, configuration?.target) }
            report(image == nil ? .unavailable : .drawing)
        case .noModel, .failed, .unknownPose, .badRequest:
            holds += 1
            let delay = min(AIDuckRemote.firstHold * pow(2, Double(min(holds - 1, 16))), AIDuckRemote.longestHold)
            holdUntil = now() + delay
            if !loggedRefusal {
                loggedRefusal = true
                AIDuckRemote.log?("duck renderer answered \(reply.status) for \(request.pose); next frame in \(delay) s")
            }
            report(.unavailable)
        }
        let frame = AIDuckRemoteFrame(request: request, image: image, beak: AIDuckRemote.saneBeak(reply.beak))
        deliver { [weak self] in
            self?.onFrame?(frame)
        }
    }

    private func lost() {
        disconnect()
        if wanted {
            phase = .waiting
            wait(path: endpoint.socketPath(), refused: false)
        } else {
            shutDown()
        }
    }

    private func disconnect() {
        stall?.cancel()
        stall = nil
        sentAt = [:]
        guard let connection else {
            return
        }
        self.connection = nil
        pipeline.reset()
        connection.release()
    }
}
