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

public final class DesktopMapSnapshots: PlatformMapSnapshots {
    public typealias EncodeJPEG = (_ rgba: [UInt8], _ width: Int, _ height: Int, _ quality: Double) -> Data?
    public typealias Deliver = (@escaping () -> Void) -> Void

    private let transport: DesktopMapTileTransport
    private let encodeJPEG: EncodeJPEG
    private let deliver: Deliver

    public init(
        transport: DesktopMapTileTransport,
        encodeJPEG: @escaping EncodeJPEG,
        deliver: @escaping Deliver = { DispatchQueue.global().async(execute: $0) }
    ) {
        self.transport = transport
        self.encodeJPEG = encodeJPEG
        self.deliver = deliver
    }

    public func jpeg(_ request: PlatformMapSnapshotRequest, completion: @escaping (Data?) -> Void) -> PlatformObservation {
        let job = Snapshot(request, encodeJPEG, deliver, completion)
        job.start(transport)
        return PlatformBlockObservation { job.cancel() }
    }
}

private struct TileCrop {
    let x: Int
    let y: Int
    let rows: Range<Int>
}

private final class Snapshot {
    private let width: Int
    private let height: Int
    private let encode: DesktopMapSnapshots.EncodeJPEG
    private let deliver: DesktopMapSnapshots.Deliver
    private let lock = NSLock()
    private var completion: ((Data?) -> Void)?
    private var pending: [DesktopMapTile: [TileCrop]] = [:]
    private var active: [DesktopMapTile: PlatformObservation] = [:]
    private var pixels: [UInt8]

    init(
        _ request: PlatformMapSnapshotRequest,
        _ encode: @escaping DesktopMapSnapshots.EncodeJPEG,
        _ deliver: @escaping DesktopMapSnapshots.Deliver,
        _ completion: @escaping (Data?) -> Void
    ) {
        width = Int(request.size.width.rounded())
        height = Int(request.size.height.rounded())
        self.encode = encode
        self.deliver = deliver
        self.completion = completion
        pixels = Array(repeating: 0, count: width * height * 4)
        guard width > 0, height > 0 else { return }

        let center = Self.mercatorY(request.latitude)
        let north = Self.mercatorY(request.latitude + request.span / 2)
        let south = Self.mercatorY(request.latitude - request.span / 2)
        let vertical = 2 * max(center - north, south - center)
        let scale = min(Double(width) * 360 / request.span, Double(height) / vertical)
        let zoom = Int(min(19, max(0, floor(log2(scale / 256)))))
        let count = 1 << zoom
        let world = count * 256
        let left = Int(floor(Double(world) * (request.longitude + 180) / 360 - Double(width) / 2 + 0.5))
        let top = Int((Double(world) * center - Double(height) / 2).rounded())
        var row = 0
        while row < height {
            let y = min(world - 1, max(0, top + row)) / 256
            let end = y == count - 1 ? height : min(height, (y + 1) * 256 - top)
            var column = 0
            while column < width {
                let offset = (left + column) & (world - 1)
                let tile = DesktopMapTile(zoom: zoom, x: offset / 256, y: y)
                let crop = TileCrop(x: column - offset % 256, y: y * 256 - top, rows: row..<end)
                pending[tile, default: []].append(crop)
                column = crop.x + 256
            }
            row = end
        }
    }

    private static func mercatorY(_ latitude: Double) -> Double {
        let degrees = max(-85.05112878, min(85.05112878, latitude))
        return (1 - asinh(tan(degrees * .pi / 180)) / .pi) / 2
    }

    func start(_ transport: DesktopMapTileTransport) {
        let tiles = Array(pending.keys)
        if tiles.isEmpty { finish(nil) }
        for tile in tiles {
            guard lock.withLock({ pending[tile] != nil }) else { return }
            let token = transport.load256RGBA(tile) { [weak self] bytes in
                self?.receive(bytes, for: tile)
            }
            let keep = lock.withLock {
                guard pending[tile] != nil else { return false }
                active[tile] = token
                return true
            }
            if !keep { token.cancel() }
        }
    }

    private func receive(_ bytes: [UInt8]?, for tile: DesktopMapTile) {
        lock.lock()
        guard let crops = pending.removeValue(forKey: tile) else {
            lock.unlock()
            return
        }
        guard let bytes, bytes.count == 256 * 256 * 4 else {
            pending.removeAll()
            lock.unlock()
            finish(nil)
            return
        }
        let token = active.removeValue(forKey: tile)
        for crop in crops {
            let first = max(0, crop.x)
            let length = (min(width, crop.x + 256) - first) * 4
            for row in crop.rows {
                let sourceY = min(255, max(0, row - crop.y))
                let source = (sourceY * 256 + first - crop.x) * 4
                let target = (row * width + first) * 4
                pixels[target..<(target + length)] = bytes[source..<(source + length)]
            }
        }
        let done = pending.isEmpty
        lock.unlock()
        withExtendedLifetime(token) {}
        guard done else { return }
        finish(encode(pixels, width, height, 0.7))
    }

    private func drain() -> [DesktopMapTile: PlatformObservation] {
        pending.removeAll()
        defer { active.removeAll() }
        return active
    }

    func cancel() {
        lock.lock()
        let callback = completion
        completion = nil
        let tokens = drain()
        lock.unlock()
        withExtendedLifetime(callback) {
            for token in tokens.values { token.cancel() }
        }
    }

    private func finish(_ data: Data?) {
        let tokens = lock.withLock { drain() }
        for token in tokens.values { token.cancel() }
        deliver {
            self.lock.withLock {
                defer { self.completion = nil }
                return self.completion
            }?(data)
        }
    }
}
