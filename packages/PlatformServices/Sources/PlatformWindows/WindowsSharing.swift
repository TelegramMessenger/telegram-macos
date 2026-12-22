import Foundation
import PlatformServices

public enum WindowsShareAnchorEdge: Equatable {
    case left
    case top
    case right
    case bottom

    public init(_ edge: PlatformRectEdge) {
        switch edge {
        case .minX:
            self = .left
        case .minY:
            self = .top
        case .maxX:
            self = .right
        case .maxY:
            self = .bottom
        }
    }
}

public struct WindowsShareRect: Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }

    public init(_ rect: CGRect) {
        self.init(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
    }
}

public enum WindowsSharePayloadItem: Equatable {
    case text(String)
    case uri(URL)
    case file(URL)
}

public struct WindowsShareRequest: Equatable {
    public let token: UInt64
    public let items: [WindowsSharePayloadItem]
    public let anchor: WindowsShareRect
    public let preferredEdge: WindowsShareAnchorEdge

    public init(
        token: UInt64,
        items: [WindowsSharePayloadItem],
        anchor: WindowsShareRect,
        preferredEdge: WindowsShareAnchorEdge
    ) {
        self.token = token
        self.items = items
        self.anchor = anchor
        self.preferredEdge = preferredEdge
    }
}

public protocol WindowsShareTransport: AnyObject {
    func showShareUI(
        _ request: WindowsShareRequest,
        for window: AnyObject,
        completion: @escaping (Bool) -> Void
    )
}

public final class WindowsSharing: PlatformSharing {
    public static let defaultMaxItems = 64

    private let transport: WindowsShareTransport
    private let maxItems: Int
    private let lock = NSLock()
    private var nextToken: UInt64 = 1
    private var pending: [UInt64: (Bool) -> Void] = [:]

    public init(transport: WindowsShareTransport, maxItems: Int = defaultMaxItems) {
        self.transport = transport
        self.maxItems = max(1, maxItems)
    }

    deinit {
        cancelAll()
    }

    public var pendingRequestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.count
    }

    public func showPicker(
        items: [PlatformShareItem],
        relativeTo rectInWindow: CGRect,
        in window: AnyObject,
        preferredEdge: PlatformRectEdge,
        completion: ((Bool) -> Void)?
    ) {
        let payload = WindowsSharing.sanitize(items, maxItems: maxItems)
        guard !payload.isEmpty else {
            completion?(false)
            return
        }

        let token: UInt64
        lock.lock()
        token = nextToken
        nextToken &+= 1
        if nextToken == 0 { nextToken = 1 }
        if let completion = completion {
            pending[token] = completion
        }
        lock.unlock()

        let request = WindowsShareRequest(
            token: token,
            items: payload,
            anchor: WindowsShareRect(rectInWindow),
            preferredEdge: WindowsShareAnchorEdge(preferredEdge)
        )
        transport.showShareUI(request, for: window) { [weak self] shared in
            self?.finish(token: token, shared: shared)
        }
    }

    public func cancel(token: UInt64) {
        finish(token: token, shared: false)
    }

    public func cancelAll() {
        let completions: [(Bool) -> Void]
        lock.lock()
        completions = Array(pending.values)
        pending.removeAll()
        lock.unlock()
        for completion in completions {
            completion(false)
        }
    }

    private func finish(token: UInt64, shared: Bool) {
        let completion: ((Bool) -> Void)?
        lock.lock()
        completion = pending.removeValue(forKey: token)
        lock.unlock()
        completion?(shared)
    }

    public static func sanitize(_ items: [PlatformShareItem], maxItems: Int = defaultMaxItems) -> [WindowsSharePayloadItem] {
        guard maxItems > 0 else { return [] }
        var result: [WindowsSharePayloadItem] = []
        result.reserveCapacity(min(items.count, maxItems))
        for item in items {
            guard result.count < maxItems else { break }
            switch item {
            case let .text(text):
                let cleaned = text.replacingOccurrences(of: "\0", with: "")
                guard !cleaned.isEmpty else { continue }
                result.append(.text(cleaned))
            case let .url(url):
                guard isAllowedURI(url) else { continue }
                result.append(.uri(url))
            case let .file(url):
                guard isAllowedFileURL(url) else { continue }
                result.append(.file(url))
            }
        }
        return result
    }

    private static func isAllowedURI(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), !url.absoluteString.contains("%00") else { return false }
        switch scheme {
        case "http", "https":
            return url.host?.isEmpty == false
        case "mailto", "tel":
            return URLComponents(string: url.absoluteString)?.percentEncodedPath.isEmpty == false
        default:
            return false
        }
    }

    private static func isAllowedFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let host = url.host?.lowercased() ?? ""
        guard host.isEmpty || host == "localhost" else { return false }
        guard url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else {
            return false
        }
        guard !url.path.isEmpty, !url.path.contains("\0"), !url.absoluteString.contains("%00") else {
            return false
        }
        return true
    }
}
