import Foundation

public final class ChatGPTLoopback {
    public static let preferredPort: UInt16 = 1455

    private let fd: Int32
    public let port: UInt16
    private let path: String
    private let product: String

    public init(preferredPort: UInt16? = ChatGPTLoopback.preferredPort, path: String = ChatGPTAccount.callbackPath, product: String = "ChatGPT") throws {
        self.path = path
        self.product = product
        var lastError: Int32 = 0
        for candidate in [preferredPort, 0].compactMap({ $0 }) {
            let socketFd = socket(AF_INET, SOCK_STREAM, 0)
            guard socketFd >= 0 else {
                throw HarnessError.invalidArgument("couldn't open a socket for the \(product) sign-in")
            }
            var yes: Int32 = 1
            setsockopt(socketFd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = candidate.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketFd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard bound == 0, listen(socketFd, 4) == 0 else {
                lastError = errno
                close(socketFd)
                continue
            }
            var actual = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &actual) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socketFd, $0, &size) }
            }
            fd = socketFd
            port = UInt16(bigEndian: actual.sin_port)
            return
        }
        throw HarnessError.invalidArgument("couldn't listen for the \(product) sign-in (errno \(lastError))")
    }

    deinit {
        close(fd)
    }

    public var redirectURI: String {
        return "http://127.0.0.1:\(port)\(path)"
    }

    public func waitForCallback(timeout: TimeInterval, cancelled: () -> Bool = { false }) -> [String: String]? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !cancelled() {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 500) > 0 else {
                continue
            }
            let client = accept(fd, nil, nil)
            guard client >= 0 else {
                continue
            }
            defer { close(client) }
            var interval = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &interval, socklen_t(MemoryLayout<timeval>.size))
            let writer = SocketWriter(fd: client)
            guard let request = try? HTTPRequestReader(source: FileDescriptorSource(fd: client)).readRequest(), request.path == path else {
                writer.respond(status: 404, contentType: "text/plain", body: Data("Not found".utf8))
                continue
            }
            let query = ChatGPTLoopback.parse(query: request.query ?? "")
            let succeeded = query["code"] != nil && query["error"] == nil
            writer.respond(status: 200, contentType: "text/html; charset=utf-8", body: Data(ChatGPTLoopback.page(succeeded: succeeded, product: product).utf8))
            return query
        }
        return nil
    }

    static func parse(query: String) -> [String: String] {
        var result: [String: String] = [:]
        for item in URLComponents(string: "?" + query)?.queryItems ?? [] {
            result[item.name] = item.value ?? ""
        }
        return result
    }

    static func page(succeeded: Bool, product: String = "ChatGPT") -> String {
        let title = succeeded ? CoreL10n.tr("chatGPTSignIn.signed.in.to", CoreL10n.argument(product)) : CoreL10n.tr("chatGPTSignIn.sign.in.didn.t.finish") //TODOLANG
        let text = succeeded ? (product == "ChatGPT" ? CoreL10n.tr("chatGPTSignIn.dictator.can.use.your.chatgpt.plan.now.you") : CoreL10n.tr("chatGPTSignIn.dictator.is.connected.to.you.can.close.this", CoreL10n.argument(product))) : CoreL10n.tr("chatGPTSignIn.go.back.to.dictator.or.telegram.and.try") //TODOLANG
        return "<!doctype html><meta charset=utf-8><title>\(title)</title><body style=\"font:16px -apple-system,sans-serif;display:grid;place-items:center;height:90vh;color:#222\"><div style=\"text-align:center\"><h2>\(title)</h2><p>\(text)</p></div>"
    }
}

public final class ChatGPTSignIn {
    public static let timeout: TimeInterval = 300

    private let account: ChatGPTAccount
    private let openURL: (URL) -> Void
    private let lock = NSLock()
    private var running = false
    private var cancelRequested = false
    private var pending: URL?

    public init(account: ChatGPTAccount, openURL: @escaping (URL) -> Void) {
        self.account = account
        self.openURL = openURL
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    public var pendingURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return pending
    }

    public func cancel() {
        lock.lock()
        cancelRequested = true
        lock.unlock()
    }

    public func run(timeout: TimeInterval = ChatGPTSignIn.timeout) -> Result<ChatGPTCredentials, HarnessFailure> {
        lock.lock()
        guard !running else {
            lock.unlock()
            return .failure(HarnessFailure(CoreL10n.message("chatGPTSignIn.a.chatgpt.sign.in.is.already.open.in"))) //TODOLANG
        }
        running = true
        cancelRequested = false
        lock.unlock()
        defer {
            lock.lock()
            running = false
            pending = nil
            lock.unlock()
        }
        let loopback: ChatGPTLoopback
        do {
            loopback = try ChatGPTLoopback()
        } catch {
            return .failure(HarnessFailure(error))
        }
        let authorization = account.beginSignIn(redirectURI: loopback.redirectURI)
        lock.lock()
        pending = authorization.url
        lock.unlock()
        openURL(authorization.url)
        guard let query = loopback.waitForCallback(timeout: timeout, cancelled: { [weak self] in
            guard let self else { return true }
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.cancelRequested
        }) else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTSignIn.the.chatgpt.sign.in.wasn.t.finished.in"))) //TODOLANG
        }
        return account.completeSignIn(authorization, callback: query)
    }
}
