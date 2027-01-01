import Foundation
import LoomApp
import LoomUI
import PlatformServices

final class MapPictures: LoomImageSource {
    private final class Load { var request: PlatformObservation? }
    private struct Wish { let tile: DesktopMapTile, update: (LoomPixelImage?, Bool) -> Void, isEmpty: Bool }
    private static let prefix = "map:", side = 256, limit = 128, atOnce = 6, widest = 6

    private let timing: DesktopMapTiming
    private var transport: DesktopMapTileTransport?, theme = 0, named: [String: PlatformImage] = [:]
    private var wanted: [DesktopMapTile] = [], wishes: [Int: Wish] = [:], wishNumber = 0, kept: [DesktopMapTile: (image: LoomPixelImage, pixels: [UInt8], use: Int)] = [:], uses = 0
    private var loads: [DesktopMapTile: Load] = [:], failures: [DesktopMapTile: (count: Int, until: Double)] = [:], retry: PlatformObservation?

    private(set) var iconName: String?, portraitName: String?
    var icon: PlatformImage? { didSet { if icon != oldValue { iconName = rename(iconName, icon) } } }
    var portrait: PlatformImage? { didSet { if portrait != oldValue { portraitName = rename(portraitName, portrait) } } }

    init(_ timing: DesktopMapTiming) { self.timing = timing }

    deinit { stop() }

    private func rename(_ old: String?, _ image: PlatformImage?) -> String? {
        if let old { named[old] = nil }
        guard let image else { return nil }
        wishNumber += 1
        let name = "\(Self.prefix)picture\(wishNumber)"
        named[name] = image
        return name
    }

    func use(_ transport: DesktopMapTileTransport?) -> String {
        stop()
        (self.transport, kept, failures, wishes) = (transport, [:], [:], [:])
        theme += 1
        fill()
        return "\(theme)/"
    }

    private func stop() {
        retry?.cancel()
        let stopped = loads.values
        loads = [:]
        for load in stopped { load.request?.cancel() }
    }

    private func tile(_ name: String) -> DesktopMapTile? {
        let parts = name.split(separator: "/").map { Int($0) }
        guard parts.count == 3, let zoom = parts[0], let x = parts[1], let y = parts[2] else { return nil }
        return DesktopMapTile(zoom: zoom, x: x, y: y)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? { named[name]?.size ?? CGSize(width: Self.side, height: Self.side) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = named[name] {
            update(Self.native(image, Platform.current.textStyles), false)
            return nil
        }
        let own = "\(Self.prefix)\(theme)/"
        guard transport != nil, name.hasPrefix(own), let tile = tile(String(name.dropFirst(own.count))) else { return nil }
        wishNumber += 1
        let number = wishNumber
        let image = sharp(tile)?.image ?? standIn(tile)
        wishes[number] = Wish(tile: tile, update: update, isEmpty: image == nil)
        if let image { update(image, false) }
        return LoomImageRequest { [weak self] in self?.wishes[number] = nil }
    }

    func want(_ names: [String]) {
        wanted = names.compactMap(tile)
        let tiles = Set(wanted)
        for (number, wish) in wishes where wish.isEmpty && tiles.contains(wish.tile) {
            guard let image = standIn(wish.tile) else { continue }
            wishes[number] = Wish(tile: wish.tile, update: wish.update, isEmpty: false)
            wish.update(image, false)
        }
        fill()
    }

    private func sharp(_ tile: DesktopMapTile) -> (image: LoomPixelImage, pixels: [UInt8])? {
        guard let found = kept[tile] else { return nil }
        uses += 1
        kept[tile]?.use = uses
        return (found.image, found.pixels)
    }

    private func standIn(_ tile: DesktopMapTile) -> LoomPixelImage? {
        let finer = (0 ..< 4).map { sharp(DesktopMapTile(zoom: tile.zoom + 1, x: tile.x * 2 + $0 % 2, y: tile.y * 2 + $0 / 2))?.pixels }
        return finer.contains { $0 == nil } ? wider(tile) ?? smaller(finer) : smaller(finer)
    }

    private func wider(_ tile: DesktopMapTile) -> LoomPixelImage? {
        for steps in 1 ... Self.widest where steps <= tile.zoom {
            guard let image = sharp(DesktopMapTile(zoom: tile.zoom - steps, x: tile.x >> steps, y: tile.y >> steps))?.image else { continue }
            let part = Self.side >> steps, mask = 1 << steps - 1
            return image.cropping(to: CGRect(x: (tile.x & mask) * part, y: (tile.y & mask) * part, width: part, height: part))
        }
        return nil
    }

    private func smaller(_ finer: [[UInt8]?]) -> LoomPixelImage? {
        guard finer.contains(where: { $0 != nil }) else { return nil }
        let half = Self.side / 2
        var pixels = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        for (index, part) in finer.enumerated() {
            guard let part else { continue }
            for row in 0 ..< half {
                var from = row * 2 * Self.side * 4, to = ((row + index / 2 * half) * Self.side + index % 2 * half) * 4
                for _ in 0 ..< half {
                    for byte in 0 ..< 4 { pixels[to + byte] = part[from + byte] }
                    (from, to) = (from + 8, to + 4)
                }
            }
        }
        return Self.picture(pixels, Platform.current.textStyles)
    }

    private func fill() {
        guard let transport else { return }
        let seen = Set(wanted)
        failures = failures.filter { seen.contains($0.key) }
        for tile in loads.keys where !seen.contains(tile) { loads.removeValue(forKey: tile)?.request?.cancel() }
        for tile in wanted where kept[tile] == nil && loads[tile] == nil && (failures[tile]?.until ?? 0) <= timing.now() {
            guard loads.count < Self.atOnce else { break }
            let load = Load()
            loads[tile] = load
            let request = transport.load256RGBA(tile) { [weak self, weak load, deliver = timing.deliver, styles = Platform.current.textStyles] bytes in
                let found = load == nil ? nil : bytes.flatMap { bytes in Self.picture(bytes, styles).map { ($0, bytes) } }
                deliver { load.map { self?.finish(tile, $0, found) } }
            }
            if loads[tile] === load { load.request = request }
        }
        retry?.cancel()
        retry = nil
        guard loads.count < Self.atOnce else { return }
        let next = wanted.compactMap { kept[$0] == nil && loads[$0] == nil ? failures[$0]?.until : nil }.min()
        retry = next.map { timing.after(max(0, $0 - timing.now())) { [weak self] in self?.fill() } }
    }

    private static func native(_ image: PlatformImage, _ styles: PlatformTextStyles) -> LoomPixelImage? { styles.native(image).map { $0 as! LoomPixelImage } }

    private static func picture(_ pixels: [UInt8], _ styles: PlatformTextStyles) -> LoomPixelImage? {
        PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))).flatMap { native($0, styles) }
    }

    private func finish(_ tile: DesktopMapTile, _ load: Load, _ found: (LoomPixelImage, [UInt8])?) {
        guard loads[tile] === load else { return }
        loads[tile] = nil
        if let found {
            uses += 1
            kept[tile] = (found.0, found.1, uses)
            failures[tile] = nil
            trim()
            for (number, wish) in wishes where wish.tile == tile {
                wishes[number] = Wish(tile: tile, update: wish.update, isEmpty: false)
                wish.update(found.0, false)
            }
        } else {
            let count = (failures[tile]?.count ?? 0) + 1
            failures[tile] = (count, timing.now() + min(60, exp2(Double(min(count, 6)))))
        }
        fill()
    }

    private func trim() {
        let spare = kept.count - max(Self.limit, wanted.count)
        guard spare > 0 else { return }
        for tile in kept.sorted(by: { $0.value.use < $1.value.use }).prefix(spare).map(\.key) { kept[tile] = nil }
    }
}
