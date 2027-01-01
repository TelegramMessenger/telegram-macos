import Foundation

public struct DesktopMapTile: Hashable {
    public let zoom: Int
    public let x: Int
    public let y: Int

    public init(zoom: Int, x: Int, y: Int) { (self.zoom, self.x, self.y) = (zoom, x, y) }
}

public protocol DesktopMapTileTransport {
    func load256RGBA(_ tile: DesktopMapTile, completion: @escaping ([UInt8]?) -> Void) -> PlatformObservation
}

public struct DesktopMapTiming {
    public typealias After = (_ seconds: Double, _ action: @escaping () -> Void) -> PlatformObservation
    public let now: () -> Double, after: After, deliver: (@escaping () -> Void) -> Void

    public init(now: @escaping () -> Double, after: @escaping After, deliver: @escaping (@escaping () -> Void) -> Void) {
        (self.now, self.after, self.deliver) = (now, after, deliver)
    }

    public static let main = DesktopMapTiming(now: { PlatformClock.now }, after: PlatformTimer.onMain, deliver: { action in DispatchQueue.main.async(execute: action) })
}

final class DesktopMapTiles {
    private final class Load { var request: PlatformObservation? }
    private static let bytesPerTile = 256 * 256 * 4

    private let transport: DesktopMapTileTransport, timing: DesktopMapTiming, limit: Int, atOnce: Int
    private var kept: [DesktopMapTile: (image: PlatformImage, use: Int)] = [:]
    private var loads: [DesktopMapTile: Load] = [:]
    private var failures: [DesktopMapTile: (count: Int, until: Double)] = [:]
    private var wanted: [DesktopMapTile] = [], uses = 0, retry: PlatformObservation?
    var onChange: (() -> Void)?

    init(_ transport: DesktopMapTileTransport, timing: DesktopMapTiming, limit: Int = 128, atOnce: Int = 6) {
        (self.transport, self.timing, self.limit, self.atOnce) = (transport, timing, limit, atOnce)
    }

    deinit { stop() }

    func image(_ tile: DesktopMapTile) -> PlatformImage? {
        guard let found = kept[tile] else { return nil }
        uses += 1
        kept[tile] = (found.image, uses)
        return found.image
    }

    func request(_ tiles: [DesktopMapTile]) {
        var seen: Set<DesktopMapTile> = []
        wanted = tiles.filter { seen.insert($0).inserted }
        failures = failures.filter { seen.contains($0.key) }
        for tile in loads.keys where !seen.contains(tile) { loads.removeValue(forKey: tile)?.request?.cancel() }
        fill()
    }

    func stop() {
        wanted = []
        retry?.cancel()
        let stopped = loads.values
        loads = [:]
        for load in stopped { load.request?.cancel() }
    }

    private func fill() {
        for tile in wanted where kept[tile] == nil && loads[tile] == nil && (failures[tile]?.until ?? 0) <= timing.now() {
            guard loads.count < atOnce else { break }
            let load = Load()
            loads[tile] = load
            let request = transport.load256RGBA(tile) { [weak self, weak load, deliver = timing.deliver] bytes in
                let image = bytes.flatMap { $0.count == Self.bytesPerTile ? PlatformImage(width: 256, height: 256, pixels: PlatformPixels(premultipliedRGBA: Data($0))) : nil }
                deliver { load.map { self?.finish(tile, $0, image) } }
            }
            if loads[tile] === load { load.request = request }
        }
        retry?.cancel()
        retry = nil
        guard loads.count < atOnce else { return }
        let next = wanted.compactMap { kept[$0] == nil && loads[$0] == nil ? failures[$0]?.until : nil }.min()
        retry = next.map { timing.after(max(0, $0 - timing.now())) { [weak self] in self?.fill() } }
    }

    private func finish(_ tile: DesktopMapTile, _ load: Load, _ image: PlatformImage?) {
        guard loads[tile] === load else { return }
        loads[tile] = nil
        if let image {
            uses += 1
            kept[tile] = (image, uses)
            failures[tile] = nil
            trim()
        } else {
            let count = (failures[tile]?.count ?? 0) + 1
            failures[tile] = (count, timing.now() + min(60, exp2(Double(min(count, 6)))))
        }
        fill()
        if image != nil { onChange?() }
    }

    private func trim() {
        let spare = kept.count - max(limit, wanted.count)
        guard spare > 0 else { return }
        for tile in kept.sorted(by: { $0.value.use < $1.value.use }).prefix(spare).map(\.key) { kept[tile] = nil }
    }
}
