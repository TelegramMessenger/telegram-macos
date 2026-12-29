import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct DesktopMapTileServer {
    public typealias Decode = (_ data: Data, _ completion: @escaping (PlatformImage?) -> Void) -> PlatformObservation

    private static let ownHosts: Set<String> = ["127.0.0.1", "::1", "localhost"], side = 256, largest = 1 << 20, timeout = 20.0, headers = ["User-Agent": "Telegram", "Accept-Language": "*"]

    private let address: String, decode: Decode

    public init?(_ address: String, decode: @escaping Decode) {
        let sample = Self.filled(address, .standard, isDark: false, DesktopMapTile(zoom: 0, x: 0, y: 0))
        guard ["{z}", "{x}", "{y}"].allSatisfy(address.contains), !sample.contains("{"), !sample.contains("}"), let url = URL(string: sample), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty,
              scheme == "https" || scheme == "http" && Self.ownHosts.contains(host) else { return nil }
        (self.address, self.decode) = (address, decode)
    }

    public func tiles(_ style: PlatformMapStyle, isDark: Bool) -> DesktopMapTileTransport? {
        guard style == .standard || address.contains("{style}") else { return nil }
        return Tiles(decode) { [address] in URL(string: Self.filled(address, style, isDark: isDark, $0)) }
    }

    static func filled(_ address: String, _ style: PlatformMapStyle, isDark: Bool, _ tile: DesktopMapTile) -> String {
        [("{style}", style.rawValue), ("{look}", isDark ? "night" : "day"), ("{z}", String(tile.zoom)), ("{x}", String(tile.x)), ("{y}", String(tile.y))]
            .reduce(address) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private final class Tiles: DesktopMapTileTransport {
        private let lock = NSLock(), decode: Decode, address: (DesktopMapTile) -> URL?
        private var idle: [BoundedDownload] = []

        init(_ decode: @escaping Decode, _ address: @escaping (DesktopMapTile) -> URL?) { (self.decode, self.address) = (decode, address) }

        func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation {
            let pending = PendingLocationRequest<[UInt8]?>(completion: completion)
            guard let url = address(tile), let line = lock.withLock({ idle.popLast() }) ?? BoundedDownload(limit: largest, timeout: timeout, headers: headers) else {
                pending.finish(nil)
                return pending
            }
            pending.keep(line.load(URLRequest(url: url)) { [weak self, weak pending, decode] data in
                if let self { self.lock.withLock { self.idle.append(line) } }
                if let data {
                    pending?.keep(decode(data) { [weak pending] in pending?.finish($0?.pixels(width: side, height: side, colorSpace: .sRGB).map { [UInt8]($0.premultipliedRGBA) }) })
                } else { pending?.finish(nil) }
            })
            return pending
        }
    }
}
