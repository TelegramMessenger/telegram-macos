import Foundation
import LoomCore
import LoomUI; import PlatformServices; import TelegramTheme
import LottiePlayer
import SwiftSignalKit

public let menuIconSize = CGSize(width: 18, height: 18)

public struct MenuIconFrames {
    public init() {}

    private static func bgra(_ image: LoomPixelImage) -> (Data, LoomColorSpace)? {
        #if canImport(CoreGraphics)
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.bitmapInfo.rawValue == LoomBitmap.bgra, let space = image.colorSpace else { return nil }
        return (image.dataProvider?.data as Data?).map { ($0, space) }
        #else
        return LoomColorSpace(name: LoomColorSpace.sRGB).map { (Data(image.pixels), $0) }
        #endif
    }

    private static func tint(_ color: PlatformColor) -> SIMD3<Double> {
        let rgb = color.sRGB
        return SIMD3(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
    }

    public func animation(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int) -> LottieAnimation? {
        guard let data = sticker.data else { return nil }
        let key = LottieAnimationEntryKey(key: .bundle(sticker.rawValue), size: menuIconSize, backingScale: scale)
        return LottieAnimation(compressed: data, key: key, type: .lottie, cachePurpose: .none, playPolicy: .framesCount(1), maximumFps: 60, colors: [LottieColor(keyPath: "", color: color)])
    }

    public func registerNames(_ register: (String, CGSize, @escaping (Int) -> LoomPixelImage?) -> Void) {
        for sticker in stickers {
            register(sticker.rawValue, menuIconSize) { template(sticker, scale: $0) }
        }
    }

    struct PlaneKey: Hashable {
        let name: String
        let scale: Int
    }

    struct FrameKey: Hashable {
        let plane: PlaneKey
        let tint: SIMD3<Double>
    }

    private static let frameLimit = 768
    private static let lock = NSLock()
    private static var planes: [PlaneKey: [UInt8]] = [:]
    private static var frames: [FrameKey: MenuIconFrame<LoomColorSpace>] = [:]
    private static var waiting: [FrameKey: [(LoomPixelImage?) -> Void]] = [:]
    private static var display: LoomColorSpace?
    private static var filter: AnyHashable?
    private static var prepared: Set<FrameKey> = []
    private static let queue = Queue(name: "org.telegram.MenuIconFrames", qos: .utility)

    private var stickers: [LocalAnimatedSticker] {
        LocalAnimatedSticker.allCases.filter { $0.rawValue.hasPrefix("menu_") }
    }

    static func cached(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int) -> LoomPixelImage? {
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: tint(color))
        lock.lock()
        refreshEnvironment()
        let frame = frames[key]
        let plane = planes[key.plane]
        lock.unlock()
        guard let frame, let plane else { return nil }
        return image(frame, plane: plane)
    }

    public func load(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int, completion: @escaping (LoomPixelImage?) -> Void) {
        if let image = Self.cached(sticker, color: color, scale: scale) {
            completion(image)
            return
        }
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: Self.tint(color))
        let everyKey = FrameKey(plane: PlaneKey(name: "", scale: scale), tint: key.tint)
        Self.lock.lock()
        let started = Self.waiting[key] != nil
        Self.waiting[key, default: []].append(completion)
        let warm = Self.prepared.insert(everyKey).inserted
        Self.lock.unlock()
        if started {
            return
        }
        Self.queue.async {
            let image = frame(sticker, color: color, scale: scale)
            Self.lock.lock()
            let completions = Self.waiting.removeValue(forKey: key) ?? []
            Self.lock.unlock()
            DispatchQueue.main.async {
                completions.forEach { $0(image) }
            }
        }
        if warm {
            prepare(color: color, scale: scale)
        }
    }

    public func prepare(color: PlatformColor, scale: Int) {
        Self.lock.lock()
        Self.prepared.insert(FrameKey(plane: PlaneKey(name: "", scale: scale), tint: Self.tint(color)))
        Self.lock.unlock()
        Self.queue.async {
            for sticker in stickers {
                _ = frame(sticker, color: color, scale: scale)
            }
        }
    }

    private func frame(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int) -> LoomPixelImage? {
        if let image = Self.cached(sticker, color: color, scale: scale) {
            return image
        }
        guard let container = animation(sticker, color: color, scale: scale)?.initialize(),
              let first = container.renderWaiting(at: container.startFrame, timeout: 0.5), let rendered = first.image else { return nil }
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: Self.tint(color))
        guard let (data, space) = Self.bgra(rendered),
              let captured = MenuIconFrame.capture(data, width: rendered.width, height: rendered.height, bytesPerRow: rendered.bytesPerRow, space: space) else { return rendered }
        Self.lock.lock()
        Self.refreshEnvironment()
        if Self.frames.count >= Self.frameLimit {
            Self.frames.removeAll()
        }
        if Self.planes[key.plane] == nil {
            Self.planes[key.plane] = captured.plane
        }
        switch captured.frame.pixels {
        case .mask where Self.planes[key.plane] != captured.plane:
            break
        default:
            Self.frames[key] = captured.frame
        }
        Self.lock.unlock()
        return rendered
    }

    private func template(_ sticker: LocalAnimatedSticker, scale: Int) -> LoomPixelImage? {
        let key = PlaneKey(name: sticker.rawValue, scale: scale)
        Self.lock.lock()
        Self.refreshEnvironment()
        var plane = Self.planes[key]
        var layout = Self.frames.first(where: { $0.key.plane == key })?.value.layout
        Self.lock.unlock()
        if plane == nil || layout == nil {
            _ = frame(sticker, color: .black, scale: scale)
            Self.lock.lock()
            plane = Self.planes[key]
            layout = Self.frames[FrameKey(plane: key, tint: Self.tint(.black))]?.layout
            Self.lock.unlock()
        }
        guard let plane, let layout else { return nil }
        return Self.image(layout.template, plane: plane)
    }

    private static func refreshEnvironment() {
        let currentDisplay = currentDisplayColorSpace()
        let currentFilter = AnyHashable(presentation.contentFilter)
        if currentDisplay != display || currentFilter != filter {
            planes.removeAll()
            frames.removeAll()
            display = currentDisplay
            filter = currentFilter
        }
    }

    private static func image(_ frame: MenuIconFrame<LoomColorSpace>, plane: [UInt8]) -> LoomPixelImage? {
        let layout = frame.layout
        return LoomBitmap.image(frame.bytes(plane: plane), width: layout.width, height: layout.height, bytesPerRow: layout.bytesPerRow, space: layout.colorSpace)
    }
}

struct MenuIconFrame<Space> {
    struct Layout {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let colorSpace: Space

        var template: MenuIconFrame<Space> { MenuIconFrame(layout: self, pixels: .mask([0, 0, 0, 0])) }
    }

    enum Pixels {
        case mask([UInt8])
        case bytes([UInt8])
    }

    let layout: Layout
    let pixels: Pixels

    static func capture(_ data: Data, width: Int, height: Int, bytesPerRow: Int, space: Space) -> (plane: [UInt8], frame: Self)? {
        guard width > 0, height > 0, bytesPerRow >= width * 4, data.count >= height * bytesPerRow else { return nil }
        var bytes = [UInt8](repeating: 0, count: height * bytesPerRow)
        var plane = [UInt8](repeating: 0, count: width * height)
        var full: [UInt8]?
        for y in 0 ..< height {
            for x in 0 ..< width {
                let base = y * bytesPerRow + x * 4
                for channel in 0 ..< 4 {
                    bytes[base + channel] = data[data.startIndex + base + channel]
                }
                let alpha = bytes[base + 3]
                plane[y * width + x] = alpha
                if alpha == 255, full == nil {
                    full = Array(bytes[base ..< base + 4])
                }
            }
        }
        let layout = Layout(width: width, height: height, bytesPerRow: bytesPerRow, colorSpace: space)
        if let full, expand(full, plane: plane, layout: layout) == bytes {
            return (plane, Self(layout: layout, pixels: .mask(full)))
        }
        return (plane, Self(layout: layout, pixels: .bytes(bytes)))
    }

    private static func expand(_ channels: [UInt8], plane: [UInt8], layout: Layout) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: layout.height * layout.bytesPerRow)
        for y in 0 ..< layout.height {
            for x in 0 ..< layout.width {
                let alpha = UInt32(plane[y * layout.width + x])
                guard alpha > 0 else { continue }
                let base = y * layout.bytesPerRow + x * 4
                for channel in 0 ..< 4 {
                    bytes[base + channel] = channel == 3 ? UInt8(alpha) : UInt8((UInt32(channels[channel]) * alpha + 127) / 255)
                }
            }
        }
        return bytes
    }

    func bytes(plane: [UInt8]) -> [UInt8] {
        switch pixels {
        case let .mask(channels): return Self.expand(channels, plane: plane, layout: layout)
        case let .bytes(raw): return raw
        }
    }
}
