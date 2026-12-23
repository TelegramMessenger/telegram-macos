import Foundation
import LoomUI; import PlatformServices; import TelegramTheme
import LottiePlayer
import SwiftSignalKit

public enum MenuIconFrames {
    public static let size = CGSize(width: 18, height: 18)
    static let renderTimeout: TimeInterval = 0.5
    static let frameLimit = 768

    struct Tint: Hashable {
        let red: Double
        let green: Double
        let blue: Double

        init(_ color: PlatformColor) {
            let rgb = color.sRGB
            self.red = Double(rgb.redComponent)
            self.green = Double(rgb.greenComponent)
            self.blue = Double(rgb.blueComponent)
        }
    }

    struct PlaneKey: Hashable {
        let name: String
        let scale: Int
    }

    struct FrameKey: Hashable {
        let plane: PlaneKey
        let tint: Tint
    }

    struct Layout {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let bitmapInfo: CGBitmapInfo
        let colorSpace: CGColorSpace
        let alphaOffset: Int
    }

    enum Pixels {
        case mask([UInt8])
        case bytes([UInt8])
    }

    struct Frame {
        let layout: Layout
        let pixels: Pixels
    }

    private static let lock = NSLock()
    private static var planes: [PlaneKey: [UInt8]] = [:]
    private static var frames: [FrameKey: Frame] = [:]
    private static var waiting: [FrameKey: [(CGImage?) -> Void]] = [:]
    private static var display: CGColorSpace?
    private static var filter: AnyHashable?
    private static var prepared: Set<FrameKey> = []
    private static let queue = Queue(name: "org.telegram.MenuIconFrames", qos: .utility)

    public static var stickers: [LocalAnimatedSticker] {
        LocalAnimatedSticker.allCases.filter { $0.rawValue.hasPrefix("menu_") }
    }

    public static func animation(_ sticker: LocalAnimatedSticker, data: Data, color: PlatformColor?, scale: Int) -> LottieAnimation {
        let colors = color.map { [LottieColor(keyPath: "", color: $0)] } ?? []
        return LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle(sticker.rawValue), size: size, backingScale: scale), type: .lottie, cachePurpose: .none, playPolicy: .framesCount(1), maximumFps: 60, colors: colors)
    }

    public static func cached(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int) -> CGImage? {
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: Tint(color))
        lock.lock()
        refreshEnvironment()
        let frame = frames[key]
        let plane = planes[key.plane]
        lock.unlock()
        guard let frame, let plane else { return nil }
        return image(frame, plane: plane)
    }

    public static func load(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int, completion: @escaping (CGImage?) -> Void) {
        if let image = cached(sticker, color: color, scale: scale) {
            completion(image)
            return
        }
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: Tint(color))
        let everyKey = FrameKey(plane: PlaneKey(name: "", scale: scale), tint: key.tint)
        lock.lock()
        let started = waiting[key] != nil
        waiting[key, default: []].append(completion)
        let warm = prepared.insert(everyKey).inserted
        lock.unlock()
        if started {
            return
        }
        queue.async {
            let image = frame(sticker, color: color, scale: scale)
            lock.lock()
            let completions = waiting.removeValue(forKey: key) ?? []
            lock.unlock()
            DispatchQueue.main.async {
                completions.forEach { $0(image) }
            }
        }
        if warm {
            prepare(stickers, color: color, scale: scale)
        }
    }

    public static func prepare(_ list: [LocalAnimatedSticker], color: PlatformColor, scale: Int) {
        lock.lock()
        prepared.insert(FrameKey(plane: PlaneKey(name: "", scale: scale), tint: Tint(color)))
        lock.unlock()
        queue.async {
            for sticker in list {
                _ = frame(sticker, color: color, scale: scale)
            }
        }
    }

    public static func frame(_ sticker: LocalAnimatedSticker, color: PlatformColor, scale: Int) -> CGImage? {
        if let image = cached(sticker, color: color, scale: scale) {
            return image
        }
        guard let data = sticker.data else { return nil }
        let animation = animation(sticker, data: data, color: color, scale: scale)
        guard let container = animation.initialize(), let rendered = container.renderWaiting(at: container.startFrame, timeout: renderTimeout)?.image else {
            return nil
        }
        let key = FrameKey(plane: PlaneKey(name: sticker.rawValue, scale: scale), tint: Tint(color))
        guard let captured = capture(rendered) else { return rendered }
        lock.lock()
        refreshEnvironment()
        if frames.count >= frameLimit {
            frames.removeAll()
        }
        if planes[key.plane] == nil {
            planes[key.plane] = captured.plane
        }
        switch captured.frame.pixels {
        case .mask where planes[key.plane] != captured.plane:
            break
        default:
            frames[key] = captured.frame
        }
        lock.unlock()
        return rendered
    }

    public static func template(_ sticker: LocalAnimatedSticker, scale: Int) -> CGImage? {
        let key = PlaneKey(name: sticker.rawValue, scale: scale)
        lock.lock()
        refreshEnvironment()
        var plane = planes[key]
        let layout = frames.first(where: { $0.key.plane == key })?.value.layout
        lock.unlock()
        if plane == nil || layout == nil {
            _ = frame(sticker, color: .black, scale: scale)
            lock.lock()
            plane = planes[key]
            let rendered = frames[FrameKey(plane: key, tint: Tint(.black))]
            lock.unlock()
            guard let plane, let rendered else { return nil }
            return image(Frame(layout: rendered.layout, pixels: .mask([0, 0, 0, 0])), plane: plane)
        }
        guard let plane, let layout else { return nil }
        return image(Frame(layout: layout, pixels: .mask([0, 0, 0, 0])), plane: plane)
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

    static func alphaOffset(_ info: CGBitmapInfo) -> Int? {
        MenuIconFrameCodec.alphaOffset(rawValue: info.rawValue, alphaMask: CGBitmapInfo.alphaInfoMask.rawValue, byteOrderMask: CGBitmapInfo.byteOrderMask.rawValue, byteOrder32Little: CGBitmapInfo.byteOrder32Little.rawValue, premultipliedFirst: CGImageAlphaInfo.premultipliedFirst.rawValue, first: CGImageAlphaInfo.first.rawValue, premultipliedLast: CGImageAlphaInfo.premultipliedLast.rawValue, last: CGImageAlphaInfo.last.rawValue)
    }

    static func capture(_ image: CGImage) -> (plane: [UInt8], frame: Frame)? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, let colorSpace = image.colorSpace, let alphaOffset = alphaOffset(image.bitmapInfo), let data = image.dataProvider?.data as Data? else { return nil }
        let codecLayout = MenuIconFrameCodec.Layout(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, alphaOffset: alphaOffset)
        guard let (plane, pixels) = MenuIconFrameCodec.classify(data: data, layout: codecLayout) else { return nil }
        let layout = Layout(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, bitmapInfo: image.bitmapInfo, colorSpace: colorSpace, alphaOffset: alphaOffset)
        switch pixels {
        case let .mask(channels): return (plane, Frame(layout: layout, pixels: .mask(channels)))
        case let .bytes(raw): return (plane, Frame(layout: layout, pixels: .bytes(raw)))
        }
    }

    static func expand(_ channels: [UInt8], plane: [UInt8], layout: Layout) -> [UInt8] {
        MenuIconFrameCodec.expand(channels, plane: plane, layout: MenuIconFrameCodec.Layout(width: layout.width, height: layout.height, bytesPerRow: layout.bytesPerRow, alphaOffset: layout.alphaOffset))
    }

    static func image(_ frame: Frame, plane: [UInt8]) -> CGImage? {
        let layout = frame.layout
        let bytes: [UInt8]
        switch frame.pixels {
        case let .mask(channels):
            bytes = expand(channels, plane: plane, layout: layout)
        case let .bytes(raw):
            bytes = raw
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: layout.width, height: layout.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: layout.bytesPerRow, space: layout.colorSpace, bitmapInfo: layout.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
