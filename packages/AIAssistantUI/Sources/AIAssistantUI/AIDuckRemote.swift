import Accelerate
import CoreGraphics
import Darwin
import Foundation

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
    let image: CGImage?
    let beak: SIMD2<Float>?
}

struct AIDuckRemoteEndpoint {
    var socketPath: () -> String
    var isTrusted: (Int32) -> Bool
    var watch: (String, @escaping () -> Void) -> (() -> Void)?
    var isSharedMemory: (Int32, Int) -> Bool = AIDuckRemote.isSharedMemory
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
        var target: CGColorSpace?

        init(width: Int, height: Int, colorSpace: CGColorSpace?) {
            self.width = width
            self.height = height
            self.space = AIDuckRemote.wireSpace(colorSpace)
            self.target = colorSpace
        }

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
    static let helloWait = 2

    private final class Connection {
        let fd: Int32
        let memory: NSData
        let welcome: DuckWire.Welcome
        var framer = DuckWire.Framer()
        var source: DispatchSourceRead?

        init(fd: Int32, memory: NSData, welcome: DuckWire.Welcome) {
            self.fd = fd
            self.memory = memory
            self.welcome = welcome
        }
    }

    var onFrame: ((AIDuckRemoteFrame) -> Void)?
    var onEvent: ((Event) -> Void)?

    private let queue: DispatchQueue
    private let endpoint: AIDuckRemoteEndpoint
    private let deliver: (@escaping () -> Void) -> Void
    private let now: () -> TimeInterval
    private var pipeline: AIDuckRemotePipeline
    private var configuration: Configuration?
    private var connection: Connection?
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
    private var conversion: (source: CGColorSpace, target: CGColorSpace, converter: vImageConverter?)?
    private var conversions = 0

    init(slots: Int = 3, maxInFlight: Int = 2, endpoint: AIDuckRemoteEndpoint = .current, queue: DispatchQueue = DispatchQueue(label: "ai-duck-remote", qos: .userInteractive), deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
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
        if let connection {
            AIDuckRemote.release(connection)
        }
    }

    static func wireSpace(_ colorSpace: CGColorSpace?) -> DuckWire.ColorSpace {
        guard let colorSpace else {
            return .sRGB
        }
        return colorSpace.name == CGColorSpace.displayP3 ? .displayP3 : .sRGB
    }

    static func sameSpace(_ lhs: CGColorSpace, _ rhs: CGColorSpace) -> Bool {
        if lhs === rhs || CFEqual(lhs, rhs) {
            return true
        }
        if let left = lhs.name, let right = rhs.name {
            return left == right
        }
        return false
    }

    static func makeConverter(from source: CGColorSpace, to target: CGColorSpace) -> vImageConverter? {
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        var from = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: Unmanaged.passUnretained(source), bitmapInfo: info, version: 0, decode: nil, renderingIntent: .defaultIntent)
        var to = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: Unmanaged.passUnretained(target), bitmapInfo: info, version: 0, decode: nil, renderingIntent: .defaultIntent)
        var error = vImage_Error(kvImageNoError)
        let made = vImageConverter_CreateWithCGImageFormat(&from, &to, nil, vImage_Flags(kvImageNoFlags), &error)
        guard error == kvImageNoError, let made else {
            return nil
        }
        return made.takeRetainedValue()
    }

    static func convert(_ converter: vImageConverter, from source: NSMutableData, to destination: NSMutableData, width: Int, height: Int) -> Bool {
        let rowBytes = width * 4
        guard width > 0, height > 0, source.length >= rowBytes * height, destination.length >= rowBytes * height else {
            return false
        }
        var input = vImage_Buffer(data: source.mutableBytes, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
        var output = vImage_Buffer(data: destination.mutableBytes, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: rowBytes)
        return vImageConvert_AnyToAny(converter, &input, &output, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }

    private func converter(from source: CGColorSpace, to target: CGColorSpace) -> vImageConverter? {
        if let conversion, AIDuckRemote.sameSpace(conversion.source, source), AIDuckRemote.sameSpace(conversion.target, target) {
            return conversion.converter
        }
        let made = AIDuckRemote.makeConverter(from: source, to: target)
        conversions += 1
        conversion = (source, target, made)
        return made
    }

    static func cgSpace(_ space: DuckWire.ColorSpace) -> CGColorSpace? {
        switch space {
        case .sRGB:
            return CGColorSpace(name: CGColorSpace.sRGB)
        case .displayP3:
            return CGColorSpace(name: CGColorSpace.displayP3)
        }
    }

    static func isSharedMemory(_ fd: Int32, _ bytes: Int) -> Bool {
        var info = pshm_fdinfo()
        let size = Int32(MemoryLayout<pshm_fdinfo>.size)
        guard proc_pidfdinfo(getpid(), fd, PROC_PIDFDPSHMINFO, &info, size) == size else {
            return false
        }
        let length = Int(info.pshminfo.pshm_stat.vst_size)
        return length >= bytes && length <= bytes + DuckWire.maximumSlotPadding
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

    var state: (phase: Phase, connects: Int, inFlight: Int, pending: Bool, watching: Bool, stalls: Int, held: Bool, conversions: Int) {
        return queue.sync { (phase, connects, pipeline.inFlight.count, pipeline.pending != nil, stopWatching != nil, stalls, now() < holdUntil, conversions) }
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
        guard !path.isEmpty, path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            unusable("the socket path can't be used: \(path)")
            return
        }
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else {
            wait(path: path, refused: false)
            return
        }
        connects += 1
        switch AIDuckRemote.open(path: path, configuration: configuration, slots: pipeline.slots, endpoint: endpoint) {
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
                    var info = stat()
                    guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else {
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

    private func read(_ connection: Connection) {
        guard connection === self.connection else {
            return
        }
        var descriptors: [Int32] = []
        let count = DuckWire.receive(connection.fd, into: &connection.framer, descriptors: &descriptors)
        guard count > 0, descriptors.isEmpty else {
            descriptors.forEach { Darwin.close($0) }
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

    private func handle(_ reply: DuckWire.Rendered, connection: Connection) {
        let outcome = pipeline.complete(sequence: reply.sequence, slot: reply.slot)
        if outcome != .unknown {
            sentAt[reply.sequence] = nil
            armStall()
        }
        guard case let .show(request) = outcome else {
            return
        }
        var image: CGImage?
        switch reply.status {
        case .ok:
            holds = 0
            holdUntil = 0
            let space: DuckWire.ColorSpace = reply.converted && connection.welcome.converts ? configuration?.space ?? .sRGB : .sRGB
            if let source = AIDuckRemote.cgSpace(space) {
                var converter: vImageConverter?
                if let target = configuration?.target, !AIDuckRemote.sameSpace(source, target) {
                    converter = self.converter(from: source, to: target)
                }
                image = AIDuckRemote.copyImage(reply, connection: connection, source: source, target: converter == nil ? nil : configuration?.target, converter: converter)
            }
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
        AIDuckRemote.release(connection)
    }

    private static func release(_ connection: Connection) {
        if let source = connection.source {
            let fd = connection.fd
            source.setCancelHandler {
                Darwin.close(fd)
            }
            source.cancel()
        } else {
            Darwin.close(connection.fd)
        }
    }

    private static func copyImage(_ reply: DuckWire.Rendered, connection: Connection, source: CGColorSpace, target: CGColorSpace?, converter: vImageConverter?) -> CGImage? {
        let welcome = connection.welcome
        let bytes = reply.width * reply.height * 4
        guard DuckWire.validSize(reply.width, reply.height), reply.slot >= 0, reply.slot < welcome.slots, bytes <= welcome.slotBytes, (reply.slot + 1) * welcome.slotBytes <= connection.memory.length else {
            return nil
        }
        let start = reply.slot * welcome.slotBytes
        let slot = Data(referencing: connection.memory)[start ..< start + bytes]
        if let converter, let target, let input = NSMutableData(capacity: bytes), let output = NSMutableData(capacity: bytes) {
            input.append(slot)
            output.length = bytes
            if convert(converter, from: input, to: output, width: reply.width, height: reply.height) {
                return makeImage(output as CFData, width: reply.width, height: reply.height, space: target)
            }
        }
        var frame = Data(capacity: bytes)
        frame.append(slot)
        return makeImage(frame as CFData, width: reply.width, height: reply.height, space: source)
    }

    private static func makeImage(_ pixels: CFData, width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: pixels) else {
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    enum OpenFailure: Error {
        case socket
        case untrusted
        case handshake
        case refused(DuckWire.WelcomeStatus)
        case version(UInt16, UInt16)
        case memory

        var isRefusal: Bool {
            switch self {
            case .untrusted, .refused:
                return true
            default:
                return false
            }
        }

        var isPermanent: Bool {
            switch self {
            case .version, .refused(.unsupportedVersion):
                return true
            default:
                return false
            }
        }

        var text: String {
            switch self {
            case .socket:
                return "no connection"
            case .untrusted:
                return "the socket is not served by Dictator"
            case .handshake:
                return "no valid answer to hello"
            case let .refused(status):
                return "refused (\(status))"
            case let .version(oldest, newest):
                return "Dictator speaks versions \(oldest)...\(newest), Telegram speaks \(DuckWire.version)"
            case .memory:
                return "the shared memory isn't usable"
            }
        }
    }

    private static func open(path: String, configuration: Configuration, slots: Int, endpoint: AIDuckRemoteEndpoint) -> Result<Connection, OpenFailure> {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return .failure(.socket)
        }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            return .failure(.socket)
        }
        memcpy(&address.sun_path, pathBytes + [0], pathBytes.count + 1)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            Darwin.close(fd)
            return .failure(.socket)
        }
        guard endpoint.isTrusted(fd) else {
            Darwin.close(fd)
            return .failure(.untrusted)
        }
        var wait = timeval(tv_sec: helloWait, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var sendWait = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendWait, socklen_t(MemoryLayout<timeval>.size))
        let hello = DuckWire.Hello(width: configuration.width, height: configuration.height, slots: slots, colorSpace: configuration.space)
        guard DuckWire.send(fd, DuckWire.encode(.hello(hello))) else {
            Darwin.close(fd)
            return .failure(.handshake)
        }
        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []
        var welcome: DuckWire.Welcome?
        var broken = false
        while welcome == nil, !broken {
            if let message = framer.next() {
                if case let .welcome(value) = message {
                    welcome = value
                } else {
                    broken = true
                }
            } else if framer.broken || DuckWire.receive(fd, into: &framer, descriptors: &descriptors) <= 0 || descriptors.count > 1 {
                broken = true
            }
        }
        let fail = { (reason: OpenFailure) -> Result<Connection, OpenFailure> in
            descriptors.forEach { Darwin.close($0) }
            Darwin.close(fd)
            return .failure(reason)
        }
        guard let welcome, !broken else {
            return fail(.handshake)
        }
        guard welcome.status == .ok else {
            return fail(welcome.status == .unsupportedVersion ? .version(welcome.oldest, welcome.version) : .refused(welcome.status))
        }
        let pixels = configuration.width * configuration.height * 4
        guard welcome.version == DuckWire.version else {
            return fail(.version(welcome.oldest, welcome.version))
        }
        guard welcome.slots == slots, welcome.width == configuration.width, welcome.height == configuration.height, welcome.slotBytes >= pixels, welcome.slotBytes <= pixels + DuckWire.maximumSlotPadding, descriptors.count == 1, framer.next() == nil, !framer.broken else {
            return fail(.handshake)
        }
        let memory = descriptors[0]
        let bytes = welcome.slots * welcome.slotBytes
        var info = stat()
        guard fstat(memory, &info) == 0, (info.st_mode & S_IFMT) != S_IFDIR, endpoint.isSharedMemory(memory, bytes), let mapped = mmap(nil, bytes, PROT_READ, MAP_SHARED, memory, 0), mapped != MAP_FAILED else {
            return fail(.memory)
        }
        Darwin.close(memory)
        var forever = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &forever, socklen_t(MemoryLayout<timeval>.size))
        let shared = NSData(bytesNoCopy: mapped, length: bytes, deallocator: { start, length in
            _ = munmap(start, length)
        })
        return .success(Connection(fd: fd, memory: shared, welcome: welcome))
    }
}
