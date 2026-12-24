import Foundation

struct AIDuckLink {
    enum Failure: Error, Equatable {
        case socket
        case untrusted
        case handshake
        case refused(DuckWire.WelcomeStatus)
        case version(UInt16, UInt16)
        case memory

        var isRefusal: Bool {
            switch self {
            case .untrusted, .refused: return true
            default: return false
            }
        }

        var isPermanent: Bool {
            switch self {
            case .version, .refused(.unsupportedVersion): return true
            default: return false
            }
        }

        var text: String {
            switch self {
            case .socket: return "no connection"
            case .untrusted: return "the socket is not served by Dictator"
            case .handshake: return "no valid answer to hello"
            case let .refused(status): return "refused (\(status))"
            case let .version(oldest, newest): return "Dictator speaks versions \(oldest)...\(newest), Telegram speaks \(DuckWire.version)"
            case .memory: return "the shared memory isn't usable"
            }
        }
    }

    static let helloWait = 2
    #if os(Linux)
    private static let readSeals: Int32 = 1034
    #endif

    let fd: Int32
    let memory: NSData
    let welcome: DuckWire.Welcome

    static func canAddress(_ path: String) -> Bool {
        !path.isEmpty && path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    }

    static func isServed(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    static func discard(_ fd: Int32) {
        close(fd)
    }

    static func isSharedMemory(_ fd: Int32, _ bytes: Int) -> Bool {
        #if os(Linux)
        var info = stat()
        guard fcntl(fd, readSeals) != -1, fstat(fd, &info) == 0 else {
            return false
        }
        let length = Int(info.st_size)
        #else
        var info = pshm_fdinfo()
        let size = Int32(MemoryLayout<pshm_fdinfo>.size)
        guard proc_pidfdinfo(getpid(), fd, PROC_PIDFDPSHMINFO, &info, size) == size else {
            return false
        }
        let length = Int(info.pshminfo.pshm_stat.vst_size)
        #endif
        return length >= bytes && length <= bytes + DuckWire.maximumSlotPadding
    }

    static func establish(path: String, hello: DuckWire.Hello, isTrusted: (Int32) -> Bool, isSharedMemory: (Int32, Int) -> Bool) -> Result<AIDuckLink, Failure> {
        guard canAddress(path) else {
            return .failure(.socket)
        }
        #if os(Linux)
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else {
            return .failure(.socket)
        }
        #if !os(Linux)
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var descriptors: [Int32] = []
        let fail = { (reason: Failure) -> Result<AIDuckLink, Failure> in
            descriptors.forEach(discard)
            discard(fd)
            return .failure(reason)
        }
        guard connects(fd, to: path) else {
            return fail(.socket)
        }
        guard isTrusted(fd) else {
            return fail(.untrusted)
        }
        limit(fd, SO_RCVTIMEO, seconds: helloWait)
        limit(fd, SO_SNDTIMEO, seconds: 1)
        guard DuckWire.send(fd, DuckWire.encode(.hello(hello))) else {
            return fail(.handshake)
        }
        var framer = DuckWire.Framer()
        var answer = framer.next()
        while answer == nil {
            guard DuckWire.receive(fd, into: &framer, descriptors: &descriptors) > 0, descriptors.count <= 1 else {
                return fail(.handshake)
            }
            answer = framer.next()
            guard !framer.broken else {
                return fail(.handshake)
            }
        }
        guard case let .welcome(welcome) = answer else {
            return fail(.handshake)
        }
        guard welcome.status == .ok else {
            return fail(welcome.status == .unsupportedVersion ? .version(welcome.oldest, welcome.version) : .refused(welcome.status))
        }
        guard welcome.version == DuckWire.version else {
            return fail(.version(welcome.oldest, welcome.version))
        }
        let pixels = hello.width * hello.height * 4
        guard welcome.slots == hello.slots, welcome.width == hello.width, welcome.height == hello.height, welcome.slotBytes >= pixels, welcome.slotBytes <= pixels + DuckWire.maximumSlotPadding, descriptors.count == 1, framer.next() == nil, !framer.broken else {
            return fail(.handshake)
        }
        let bytes = welcome.slots * welcome.slotBytes
        guard isSharedMemory(descriptors[0], bytes), let memory = map(descriptors[0], bytes) else {
            return fail(.memory)
        }
        discard(descriptors[0])
        limit(fd, SO_RCVTIMEO, seconds: 0)
        return .success(AIDuckLink(fd: fd, memory: memory, welcome: welcome))
    }

    private static func connects(_ fd: Int32, to path: String) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        memcpy(&address.sun_path, pathBytes + [0], pathBytes.count + 1)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
    }

    private static func limit(_ fd: Int32, _ option: Int32, seconds: Int) {
        var wait = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, option, &wait, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func map(_ descriptor: Int32, _ bytes: Int) -> NSData? {
        var info = stat()
        guard bytes > 0, fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) != S_IFDIR,
              let mapped = mmap(nil, bytes, PROT_READ, MAP_SHARED, descriptor, 0), mapped != MAP_FAILED else {
            return nil
        }
        return NSData(bytesNoCopy: mapped, length: bytes, deallocator: { start, length in
            _ = munmap(start, length)
        })
    }
}
