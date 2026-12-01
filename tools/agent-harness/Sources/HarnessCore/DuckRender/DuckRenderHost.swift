import Accelerate
import CoreGraphics
import Darwin
import Foundation
import HarnessObjC

protocol DuckFrameDrawing: AnyObject {
    func draw(_ request: DuckWire.Render, into pixels: UnsafeMutableRawPointer, bytesPerRow: Int) -> (status: DuckWire.RenderStatus, beak: SIMD2<Float>?)
}

final class DuckRenderEngine: DuckFrameDrawing {
    let renderer: DuckRenderer

    init?(rig url: URL) {
        guard let rig = DuckRig.load(contentsOf: url), let renderer = DuckRenderer(rig: rig) else {
            return nil
        }
        self.renderer = renderer
    }

    func draw(_ request: DuckWire.Render, into pixels: UnsafeMutableRawPointer, bytesPerRow: Int) -> (status: DuckWire.RenderStatus, beak: SIMD2<Float>?) {
        guard let style = DuckStyle(rawValue: request.style), let pose = renderer.rig.pose(named: request.pose) else {
            return (.unknownPose, nil)
        }
        var frame = DuckFrame(pose: pose, sample: request.sample, style: style)
        frame.dim = min(max(request.dim, 0), 1)
        frame.look = SIMD2<Float>(request.lookX, request.lookY)
        for add in request.adds {
            frame.adds[add.name] = min(max(add.value, -1), 1)
        }
        guard renderer.render(frame, width: request.width, height: request.height, into: pixels, bytesPerRow: bytesPerRow) else {
            return (.failed, nil)
        }
        return (.ok, renderer.anchor("beak", in: frame))
    }
}

public final class DuckRenderHost {
    static let socketName = "duck.sock"
    static let sandboxedSocketName = "agent-duck.sock"
    static let idleRelease: TimeInterval = 30
    static let maximumConnections = 8
    static let helloWait = 5
    static let firstLoadRetry: TimeInterval = 5
    static let longestLoadRetry: TimeInterval = 300

    private static var current: DuckRenderHost?
    private static let currentLock = NSLock()

    private let load: () -> DuckFrameDrawing?
    private let modelStamp: () -> String?
    private let now: () -> TimeInterval
    private let refusal: (Int32) -> String?
    private let log: (String) -> Void
    private let idleRelease: TimeInterval
    private let lock = NSLock()
    private var listeners: [(fd: Int32, path: String)] = []
    private var clients: Set<Int32> = []
    private var stopped = false
    private let renderLock = NSLock()
    private var engine: DuckFrameDrawing?
    private var lastUse: TimeInterval = 0
    private var releaseTimer: DispatchSourceTimer?
    private let timerQueue = DispatchQueue(label: "duck-render-host.idle", qos: .utility)
    private var loadCount = 0
    private var releaseCount = 0
    private var renderStopped = false
    private var loadFailure: (stamp: String, failures: Int, retryAt: TimeInterval)?

    init(load: @escaping () -> DuckFrameDrawing?, modelStamp: @escaping () -> String?, refusal: @escaping (Int32) -> String? = { _ in nil }, log: @escaping (String) -> Void = { _ in }, idleRelease: TimeInterval = DuckRenderHost.idleRelease, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.load = load
        self.modelStamp = modelStamp
        self.now = now
        self.refusal = refusal
        self.log = log
        self.idleRelease = idleRelease
    }

    static func rigURL(in bundle: Bundle = .main) -> URL? {
        return bundle.resourceURL?.appendingPathComponent("Duck/\(DuckRig.fileName).xz")
    }

    static func stamp(_ url: URL?) -> String? {
        guard let url, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)|\(modified)"
    }

    static func socketPaths(_ paths: HarnessPaths) -> [String] {
        var result = [paths.root.appendingPathComponent(socketName).path]
        if paths.isStandardRoot, let shared = paths.sandboxedTelegramSocket?.deletingLastPathComponent().appendingPathComponent(sandboxedSocketName) {
            result.append(shared.path)
        }
        return result
    }

    public static func startForApp(paths: HarnessPaths, journal: Journal) {
        let rig = rigURL()
        let host = DuckRenderHost(load: {
            rig.flatMap { DuckRenderEngine(rig: $0) }
        }, modelStamp: {
            stamp(rig)
        }, refusal: { fd in
            ClientPeer.refusal(fd: fd, method: "DUCK", path: "/v1/duck")
        }, log: { journal.log("duck", $0) })
        currentLock.lock()
        let previous = current
        current = host
        currentLock.unlock()
        previous?.stop()
        for path in socketPaths(paths) {
            host.listen(at: path)
        }
    }

    public static func stopForApp() {
        currentLock.lock()
        let host = current
        current = nil
        currentLock.unlock()
        host?.stop()
    }

    @discardableResult
    func listen(at path: String) -> Bool {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            log("no duck socket: socket() failed (\(errno))")
            return false
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            log("no duck socket: the path is too long: \(path)")
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let previousMask = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previousMask)
        guard bound == 0, Darwin.listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            log("no duck socket at \(path): \(String(cString: strerror(code)))")
            return false
        }
        chmod(path, 0o600)
        lock.lock()
        guard !stopped else {
            lock.unlock()
            close(fd)
            unlink(path)
            return false
        }
        listeners.append((fd, path))
        lock.unlock()
        Thread.detachNewThread { [weak self] in
            self?.acceptLoop(fd)
        }
        log("duck renderer listening on \(path)")
        return true
    }

    func stop() {
        lock.lock()
        stopped = true
        let closing = listeners
        listeners = []
        for fd in clients {
            shutdown(fd, SHUT_RDWR)
        }
        lock.unlock()
        for listener in closing {
            close(listener.fd)
            unlink(listener.path)
        }
        renderLock.lock()
        renderStopped = true
        engine = nil
        releaseTimer?.cancel()
        releaseTimer = nil
        renderLock.unlock()
    }

    var counts: (loads: Int, releases: Int) {
        renderLock.lock()
        defer { renderLock.unlock() }
        return (loadCount, releaseCount)
    }

    var hasEngine: Bool {
        renderLock.lock()
        defer { renderLock.unlock() }
        return engine != nil
    }

    var connectionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return clients.count
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                let code = errno
                guard !isStopped, [EINTR, ECONNABORTED, EMFILE, ENFILE, ENOBUFS, ENOMEM, EAGAIN].contains(code) else {
                    return
                }
                if ![EINTR, ECONNABORTED].contains(code) {
                    usleep(100_000)
                }
                continue
            }
            var noSignal: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            lock.lock()
            guard !stopped, clients.count < DuckRenderHost.maximumConnections else {
                lock.unlock()
                close(client)
                continue
            }
            clients.insert(client)
            lock.unlock()
            Thread.detachNewThread { [weak self] in
                guard let self else {
                    close(client)
                    return
                }
                self.serve(client)
                self.finish(client)
            }
        }
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func finish(_ fd: Int32) {
        lock.lock()
        clients.remove(fd)
        close(fd)
        lock.unlock()
    }

    private struct Region {
        let base: UnsafeMutableRawPointer
        let bytes: Int
        let slots: Int
        let slotBytes: Int
        let width: Int
        let height: Int
        let converter: vImageConverter?
        let scratch: UnsafeMutableRawPointer?
    }

    static func slotBytes(width: Int, height: Int) -> Int {
        let page = Int(getpagesize())
        return (width * height * 4 + page - 1) / page * page
    }

    static func makeSharedMemory(bytes: Int) -> (fd: Int32, base: UnsafeMutableRawPointer)? {
        let name = "/tgduck.\(getpid()).\(UInt32.random(in: 0 ... UInt32.max))"
        let fd = duck_shared_memory_create(name, off_t(bytes))
        guard fd >= 0 else {
            return nil
        }
        guard let base = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), base != MAP_FAILED else {
            close(fd)
            return nil
        }
        return (fd, base)
    }

    static func converter(to space: DuckWire.ColorSpace) -> vImageConverter? {
        guard space == .displayP3, let target = CGColorSpace(name: CGColorSpace.displayP3), let source = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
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

    private func serve(_ fd: Int32) {
        var wait = timeval(tv_sec: DuckRenderHost.helloWait, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var sendWait = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &sendWait, socklen_t(MemoryLayout<timeval>.size))
        if let refused = refusal(fd) {
            log("refused a duck client: \(refused)")
            return
        }
        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []
        var region: Region?
        defer {
            descriptors.forEach { close($0) }
            if let region {
                munmap(region.base, region.bytes)
                region.scratch?.deallocate()
            }
        }
        while true {
            let message = framer.next()
            if framer.broken {
                return
            }
            guard let message else {
                if DuckWire.receive(fd, into: &framer, descriptors: &descriptors) <= 0 || !descriptors.isEmpty {
                    return
                }
                continue
            }
            switch message {
            case let .hello(hello):
                guard region == nil else {
                    return
                }
                guard (DuckWire.oldestVersion ... DuckWire.version).contains(hello.version) else {
                    _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .unsupportedVersion))))
                    return
                }
                guard DuckWire.validSize(hello.width, hello.height), (1 ... DuckWire.maximumSlots).contains(hello.slots) else {
                    _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .badConfiguration))))
                    return
                }
                guard modelStamp() != nil else {
                    _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .unavailable))))
                    return
                }
                let slotBytes = DuckRenderHost.slotBytes(width: hello.width, height: hello.height)
                guard let shared = DuckRenderHost.makeSharedMemory(bytes: slotBytes * hello.slots) else {
                    _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .unavailable))))
                    return
                }
                let converter = DuckRenderHost.converter(to: hello.colorSpace)
                let scratch = converter == nil ? nil : UnsafeMutableRawPointer.allocate(byteCount: hello.width * hello.height * 4, alignment: 16)
                region = Region(base: shared.base, bytes: slotBytes * hello.slots, slots: hello.slots, slotBytes: slotBytes, width: hello.width, height: hello.height, converter: converter, scratch: scratch)
                let welcome = DuckWire.Welcome(version: hello.version, status: .ok, slots: hello.slots, width: hello.width, height: hello.height, slotBytes: slotBytes, converts: converter != nil)
                let sent = DuckWire.send(fd, DuckWire.encode(.welcome(welcome)), passing: shared.fd)
                close(shared.fd)
                guard sent else {
                    return
                }
                var idle = timeval(tv_sec: 0, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &idle, socklen_t(MemoryLayout<timeval>.size))
            case let .render(request):
                guard let region else {
                    return
                }
                let reply = render(request, region: region)
                guard DuckWire.send(fd, DuckWire.encode(.rendered(reply))) else {
                    return
                }
            case .welcome, .rendered:
                return
            }
        }
    }

    private func render(_ request: DuckWire.Render, region: Region) -> DuckWire.Rendered {
        var reply = DuckWire.Rendered(sequence: request.sequence, slot: request.slot, status: .badRequest)
        guard request.slot >= 0, request.slot < region.slots, DuckWire.validSize(request.width, request.height), request.width * request.height * 4 <= region.slotBytes, request.sample.isFinite, request.dim.isFinite, request.lookX.isFinite, request.lookY.isFinite, request.adds.allSatisfy({ $0.value.isFinite }) else {
            return reply
        }
        let converts = region.converter != nil && request.width == region.width && request.height == region.height
        let slot = region.base + request.slot * region.slotBytes
        let started = DispatchTime.now().uptimeNanoseconds
        renderLock.lock()
        guard !renderStopped else {
            renderLock.unlock()
            reply.status = .noModel
            return reply
        }
        if engine == nil {
            loadEngine()
        }
        lastUse = now()
        guard let engine else {
            renderLock.unlock()
            reply.status = .noModel
            return reply
        }
        let target = converts ? region.scratch! : slot
        let drawn = engine.draw(request, into: target, bytesPerRow: request.width * 4)
        armRelease()
        renderLock.unlock()
        reply.status = drawn.status
        reply.beak = drawn.beak
        if drawn.status == .ok {
            reply.width = request.width
            reply.height = request.height
            if converts, let converter = region.converter {
                var source = vImage_Buffer(data: target, height: vImagePixelCount(request.height), width: vImagePixelCount(request.width), rowBytes: request.width * 4)
                var destination = vImage_Buffer(data: slot, height: vImagePixelCount(request.height), width: vImagePixelCount(request.width), rowBytes: request.width * 4)
                if vImageConvert_AnyToAny(converter, &source, &destination, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError {
                    reply.converted = true
                } else {
                    memcpy(slot, target, request.width * request.height * 4)
                }
            }
        }
        reply.micros = UInt32(clamping: (DispatchTime.now().uptimeNanoseconds - started) / 1000)
        return reply
    }

    private func loadEngine() {
        let stamp = modelStamp()
        if let failure = loadFailure, failure.stamp == stamp ?? "", now() < failure.retryAt {
            return
        }
        engine = stamp == nil ? nil : load()
        loadCount += 1
        guard engine == nil else {
            loadFailure = nil
            return
        }
        let failures = (loadFailure?.stamp == stamp ?? "" ? loadFailure?.failures ?? 0 : 0) + 1
        let delay = min(DuckRenderHost.firstLoadRetry * pow(2, Double(min(failures - 1, 16))), DuckRenderHost.longestLoadRetry)
        loadFailure = (stamp ?? "", failures, now() + delay)
        log("the duck model couldn't be loaded; next try in \(Int(delay)) s")
    }

    private func armRelease() {
        guard releaseTimer == nil, !renderStopped else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        let period = max(idleRelease / 3, 0.05)
        timer.schedule(deadline: .now() + period, repeating: period, leeway: .milliseconds(Int(period * 250)))
        timer.setEventHandler { [weak self] in
            self?.releaseIfIdle()
        }
        releaseTimer = timer
        timer.resume()
    }

    private func releaseIfIdle() {
        renderLock.lock()
        defer { renderLock.unlock() }
        guard engine != nil, now() - lastUse >= idleRelease else {
            return
        }
        engine = nil
        releaseCount += 1
        releaseTimer?.cancel()
        releaseTimer = nil
        log("released the duck renderer after \(Int(idleRelease)) s without frames")
    }
}
