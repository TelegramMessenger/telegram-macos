import Foundation

final class AIDuckConnection {
    static let helloWait = 2
    static let pathCapacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    #if canImport(Musl)
    private static let streamSocket = SOCK_STREAM | SOCK_CLOEXEC
    #elseif os(Linux) || os(Android)
    private static let streamSocket = Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue)
    #else
    private static let streamSocket = SOCK_STREAM
    #endif

    let fd: Int32
    let welcome: DuckWire.Welcome
    var framer = DuckWire.Framer()
    var source: DispatchSourceRead?
    private let memory: NSData

    private init(fd: Int32, memory: NSData, welcome: DuckWire.Welcome) {
        self.fd = fd
        self.memory = memory
        self.welcome = welcome
    }

    static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    func release() {
        guard let source else {
            close(fd)
            return
        }
        source.setCancelHandler { [fd] in close(fd) }
        source.cancel()
    }

    func receive() -> Bool {
        var descriptors: [Int32] = []
        let count = DuckWire.receive(fd, into: &framer, descriptors: &descriptors)
        descriptors.forEach { close($0) }
        return count > 0 && descriptors.isEmpty
    }

    func copyPixels(_ reply: DuckWire.Rendered, space: DuckWire.ColorSpace) -> AIDuckPixels? {
        let bytes = reply.width * reply.height * 4
        guard DuckWire.validSize(reply.width, reply.height), reply.slot >= 0, reply.slot < welcome.slots, bytes <= welcome.slotBytes, (reply.slot + 1) * welcome.slotBytes <= memory.length else {
            return nil
        }
        let start = reply.slot * welcome.slotBytes
        var frame = Data(capacity: bytes)
        frame.append(Data(referencing: memory)[start ..< start + bytes])
        return AIDuckPixels(premultipliedBGRA: frame, width: reply.width, height: reply.height, space: space)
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

    private static func setTimeout(_ fd: Int32, _ option: Int32, seconds: Int) {
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, option, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    static func open(path: String, configuration: AIDuckRemote.Configuration, slots: Int, endpoint: AIDuckRemoteEndpoint) -> Result<AIDuckConnection, OpenFailure> {
        let fd = socket(AF_UNIX, streamSocket, 0)
        guard fd >= 0 else {
            return .failure(.socket)
        }
        #if !os(Linux) && !os(Android)
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < pathCapacity else {
            close(fd)
            return .failure(.socket)
        }
        memcpy(&address.sun_path, pathBytes + [0], pathBytes.count + 1)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            close(fd)
            return .failure(.socket)
        }
        guard endpoint.isTrusted(fd) else {
            close(fd)
            return .failure(.untrusted)
        }
        setTimeout(fd, SO_RCVTIMEO, seconds: helloWait)
        setTimeout(fd, SO_SNDTIMEO, seconds: 1)
        let hello = DuckWire.Hello(width: configuration.width, height: configuration.height, slots: slots, colorSpace: configuration.space)
        guard DuckWire.send(fd, DuckWire.encode(.hello(hello))) else {
            close(fd)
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
        let fail = { (reason: OpenFailure) -> Result<AIDuckConnection, OpenFailure> in
            descriptors.forEach { close($0) }
            close(fd)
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
        close(memory)
        setTimeout(fd, SO_RCVTIMEO, seconds: 0)
        let shared = NSData(bytesNoCopy: mapped, length: bytes, deallocator: { start, length in
            _ = munmap(start, length)
        })
        return .success(AIDuckConnection(fd: fd, memory: shared, welcome: welcome))
    }
}
