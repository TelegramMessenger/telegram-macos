import Foundation
import LoomCore
import XCTest
@testable import AIAssistantUI

private let bindSocket = bind

class AIDuckRemoteTestCase: XCTestCase {
    let configuration = AIDuckRemote.Configuration(width: 4, height: 4, space: .sRGB)

    func request(_ sample: Double, tag: String = "") -> AIDuckFrameRequest {
        return AIDuckFrameRequest(pose: "chat", style: .blue, sample: sample, tag: tag)
    }

    enum Behavior {
        case normal
        case extraDescriptors
        case noModel
        case silent
        case oldVersion
        case refuse
        case strangeBeak
    }

    final class FakeServer {
        #if os(Linux)
        private static let stream = Int32(SOCK_STREAM.rawValue)
        #else
        private static let stream = SOCK_STREAM
        #endif
        let path: String
        var behavior = Behavior.normal
        private var listener: Int32 = -1
        private let lock = NSLock()
        private var renders: [UInt32] = []
        private var hellos = 0
        private var clients: Set<Int32> = []
        var delay: useconds_t = 0
        var makeMemory = AIDuckRemoteTestCase.temporaryFile

        init(path: String) {
            self.path = path
        }

        var seen: (hellos: Int, renders: [UInt32]) {
            lock.lock()
            defer { lock.unlock() }
            return (hellos, renders)
        }

        func start() {
            unlink(path)
            let fd = socket(AF_UNIX, Self.stream, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            precondition(path.utf8.count < MemoryLayout.size(ofValue: address.sun_path))
            memcpy(&address.sun_path, Array(path.utf8) + [0], path.utf8.count + 1)
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bindSocket(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            listen(fd, 4)
            listener = fd
            Thread.detachNewThread { [self] in
                while true {
                    let client = accept(fd, nil, nil)
                    guard client >= 0 else {
                        return
                    }
                    self.lock.lock()
                    self.clients.insert(client)
                    self.lock.unlock()
                    Thread.detachNewThread { [self] in
                        self.serve(client)
                        self.lock.lock()
                        self.clients.remove(client)
                        self.lock.unlock()
                        close(client)
                    }
                }
            }
        }

        func stop() {
            shutdown(listener, Int32(SHUT_RDWR))
            close(listener)
            unlink(path)
            lock.lock()
            clients.forEach { shutdown($0, Int32(SHUT_RDWR)) }
            lock.unlock()
        }

        private func serve(_ fd: Int32) {
            var framer = DuckWire.Framer()
            var descriptors: [Int32] = []
            var memory: Int32 = -1
            defer {
                if memory >= 0 {
                    close(memory)
                }
            }
            var slotBytes = 0
            while true {
                guard let message = framer.next() else {
                    if DuckWire.receive(fd, into: &framer, descriptors: &descriptors) <= 0 {
                        return
                    }
                    continue
                }
                switch message {
                case let .hello(hello):
                    lock.lock()
                    hellos += 1
                    lock.unlock()
                    if behavior == .oldVersion {
                        _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(version: 6, oldest: 5, status: .unsupportedVersion))))
                        return
                    }
                    if behavior == .refuse {
                        _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .unavailable))))
                        return
                    }
                    slotBytes = hello.width * hello.height * 4
                    let file = makeMemory(slotBytes * hello.slots)
                    let welcome = DuckWire.encode(.welcome(DuckWire.Welcome(status: .ok, slots: hello.slots, width: hello.width, height: hello.height, slotBytes: slotBytes)))
                    if behavior == .extraDescriptors {
                        _ = AIDuckWireTests.sendDescriptors(fd, welcome, [file, file, file])
                        close(file)
                    } else {
                        _ = AIDuckWireTests.sendDescriptors(fd, welcome, [file])
                        if memory >= 0 {
                            close(memory)
                        }
                        memory = file
                    }
                case let .render(render):
                    lock.lock()
                    renders.append(render.sequence)
                    lock.unlock()
                    if delay > 0 {
                        usleep(delay)
                    }
                    if behavior == .silent {
                        continue
                    }
                    if behavior == .noModel {
                        _ = DuckWire.send(fd, DuckWire.encode(.rendered(DuckWire.Rendered(sequence: render.sequence, slot: render.slot, status: .noModel))))
                        continue
                    }
                    var pixels = [UInt8](repeating: UInt8(truncatingIfNeeded: Int(render.sample)), count: render.width * render.height * 4)
                    if render.sample == 77 {
                        for index in 0 ..< render.width * render.height {
                            pixels[index * 4] = 0
                            pixels[index * 4 + 1] = 0
                            pixels[index * 4 + 2] = 200
                            pixels[index * 4 + 3] = 255
                        }
                    }
                    _ = pwrite(memory, pixels, pixels.count, off_t(render.slot * slotBytes))
                    let beak = behavior == .strangeBeak ? SIMD2<Float>(.nan, 1e9) : SIMD2<Float>(Float(render.sample) / 10, 0)
                    _ = DuckWire.send(fd, DuckWire.encode(.rendered(DuckWire.Rendered(sequence: render.sequence, slot: render.slot, status: .ok, width: render.width, height: render.height, beak: beak))))
                default:
                    return
                }
            }
        }
    }

    final class Frames {
        let lock = NSLock()
        private var items: [AIDuckRemoteFrame] = []
        private var received: [AIDuckPixels] = []

        func add(_ frame: AIDuckRemoteFrame) {
            lock.lock()
            items.append(frame)
            lock.unlock()
        }

        func add(_ frame: AIDuckPixels) {
            lock.lock()
            received.append(frame)
            lock.unlock()
        }

        var pixels: [AIDuckPixels] {
            lock.lock()
            defer { lock.unlock() }
            return received
        }

        var all: [AIDuckRemoteFrame] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }

        func wait(for count: Int, timeout: TimeInterval = 3) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while all.count < count, Date() < deadline {
                usleep(5_000)
            }
            return all.count >= count
        }
    }

    func startServer(behavior: Behavior = .normal, delay: useconds_t = 0) -> FakeServer {
        let server = FakeServer(path: socketPath())
        server.behavior = behavior
        server.delay = delay
        server.start()
        return server
    }

    func makeRemote(path: String, watcher: ((@escaping () -> Void) -> Void)? = nil, maxInFlight: Int = 2, realMemoryCheck: Bool = false) -> (AIDuckRemote, Frames) {
        let frames = Frames()
        var endpoint = AIDuckRemoteEndpoint(socketPath: { path }, isTrusted: { _ in true }, watch: { _, changed in
            watcher?(changed)
            return {}
        }, makeImage: { pixels, target in
            frames.add(pixels)
            #if os(Linux)
            return LoomPixelImage(width: pixels.width, height: pixels.height, bytesPerRow: pixels.width * 4, pixels: Array(pixels.premultipliedBGRA))
            #else
            return AIDuckRemote.makeImage(pixels, target: target)
            #endif
        })
        if !realMemoryCheck {
            endpoint.isSharedMemory = { _, _ in true }
        }
        let remote = AIDuckRemote(slots: 3, maxInFlight: maxInFlight, endpoint: endpoint, deliver: { $0() })
        remote.onFrame = { frames.add($0) }
        return (remote, frames)
    }

    static func openDescriptors() -> Set<Int32> {
        return Set((0 ..< 4096).filter { fcntl(Int32($0), F_GETFD) != -1 }.map { Int32($0) })
    }

    static func temporaryFile(size: Int) -> Int32 {
        var template = Array("/tmp/dkr-XXXXXX".utf8CString)
        let file = mkstemp(&template)
        unlink(String(cString: template))
        ftruncate(file, off_t(size))
        return file
    }

    func socketPath() -> String {
        return "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
    }

    func settle(_ remote: AIDuckRemote, until done: (AIDuckRemote) -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(remote), Date() < deadline {
            usleep(10_000)
        }
        return done(remote)
    }
}
