import Foundation

public enum DesktopSharePayloadItem: Equatable {
    case text(String)
    case uri(URL)
    case file(URL)
}

public struct DesktopShareRequest: Equatable {
    public let items: [DesktopSharePayloadItem]
}

public protocol DesktopShareTransport: AnyObject {
    func showShareUI(
        _ request: DesktopShareRequest,
        for window: AnyObject,
        completion: @escaping (Bool) -> Void
    )
}

public final class DesktopSharing: PlatformSharing {
    public static let defaultMaxItems = 64

    private let transport: DesktopShareTransport
    private let maxItems: Int

    public init(transport: DesktopShareTransport, maxItems: Int = defaultMaxItems) {
        self.transport = transport
        self.maxItems = max(1, maxItems)
    }

    public func showPicker(
        items: [PlatformShareItem],
        relativeTo rectInWindow: CGRect,
        in window: AnyObject,
        preferredEdge: PlatformRectEdge,
        completion: ((Bool) -> Void)?
    ) {
        let payload = DesktopSharing.sanitize(items, maxItems: maxItems)
        guard !payload.isEmpty else {
            completion?(false)
            return
        }

        transport.showShareUI(DesktopShareRequest(items: payload), for: window) { completion?($0) }
    }

    public static func sanitize(_ items: [PlatformShareItem], maxItems: Int = defaultMaxItems) -> [DesktopSharePayloadItem] {
        guard maxItems > 0 else { return [] }
        var result: [DesktopSharePayloadItem] = []
        result.reserveCapacity(min(items.count, maxItems))
        for item in items {
            guard result.count < maxItems else { break }
            switch item {
            case let .text(text):
                let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value != 0 }))
                guard !cleaned.isEmpty else { continue }
                result.append(.text(cleaned))
            case let .url(url):
                guard DesktopWorkspace.validExternalURI(from: url) != nil else { continue }
                result.append(.uri(url))
            case let .file(url):
                guard DesktopWorkspace.isLocalFileURL(url, requiresLeadingSlash: !PlatformShareMessage.isWindows) else { continue }
                result.append(.file(url))
            }
        }
        return result
    }
}
