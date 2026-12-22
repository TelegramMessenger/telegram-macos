import Cocoa
import PlatformServices; import Colors
import SwiftSignalKit
import TelegramContext
import UniqueGiftRenderer
import LoomUI

public final class UniqueGiftLoomImages: LoomImageSource {
    public var onHeaderReady: ((String) -> Void)?
    private static let prefix = "uniqueGiftBackdrop:"
    static let glyphPrefix = "uniqueGiftGlyph:"

    private static let renderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "org.telegram.uniqueGiftLoomImages"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        return queue
    }()

    private struct Backdrop: Hashable {
        let colors: UniqueGiftColors
        let patternId: Int64?
        let style: UniqueGiftBackgroundStyle
        let fades: Bool
        var patternOnly = false
    }

    private struct Keys {
        let full: UniqueGiftBackgroundKey
        let plain: UniqueGiftBackgroundKey
    }

    private final class Resolved {
        let backdrop: Backdrop
        var keys: Keys?

        init(backdrop: Backdrop) {
            self.backdrop = backdrop
        }

        func keys(size: CGSize, scale: CGFloat, space: CGColorSpace) -> Keys {
            if let keys, keys.full.geometry.size == size, keys.full.scale == scale, keys.full.colorSpace === space {
                return keys
            }
            var geometry = backdrop.style.geometry(size: size)
            if backdrop.patternOnly { geometry.patternOnly = true }
            let full = UniqueGiftBackgroundKey(geometry: geometry, colors: backdrop.colors, glyphId: backdrop.patternId, scale: scale, colorSpace: space)
            let plain = backdrop.patternId == nil ? full : UniqueGiftBackgroundKey(geometry: geometry, colors: backdrop.colors, glyphId: nil, scale: scale, colorSpace: space)
            let keys = Keys(full: full, plain: plain)
            self.keys = keys
            return keys
        }
    }

    private final class Load {
        private(set) var cancelled = false
        var delivered = false
        var onReady: (() -> Void)?
        private var update: ((CGImage?, Bool) -> Void)?
        private let fades: Bool
        let full: UniqueGiftBackgroundKey

        init(update: @escaping (CGImage?, Bool) -> Void, fades: Bool, full: UniqueGiftBackgroundKey) {
            self.update = update
            self.fades = fades
            self.full = full
        }

        func cancel() {
            cancelled = true
            update = nil
        }

        func render(_ key: UniqueGiftBackgroundKey, glyph: CGImage?) {
            UniqueGiftLoomImages.renderQueue.addOperation { [weak self] in
                guard let self, !self.cancelled else { return }
                let image = UniqueGiftBackgroundCache.shared.image(for: key, glyph: glyph)
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.cancelled, let image, let update = self.update else { return }
                    update(image, self.fades && !self.delivered)
                    self.delivered = true
                    if key == self.full { self.onReady?() }
                }
            }
        }
    }

    private final class GlyphWait {
        let disposable = MetaDisposable()
        var loads: [Load] = []

        func add(_ load: Load) {
            if loads.count >= 16 {
                loads.removeAll { $0.cancelled }
            }
            loads.append(load)
        }
    }

    private weak var context: (any AccountContextProtocol)?
    private let fallback: LoomImageSource?
    private var patterns: [Int64: UniqueGiftBackgroundContent.Pattern] = [:]
    private static var parsed: [String: Resolved] = [:]
    private static var names: [Backdrop: String] = [:]
    private var glyphWaits: [Int64: GlyphWait] = [:]

    public init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil) {
        self.context = context
        self.fallback = fallback
    }

    deinit {
        for wait in glyphWaits.values {
            wait.disposable.dispose()
        }
    }

    private func waitForGlyph(_ patternId: Int64, _ load: Load) {
        if let wait = glyphWaits[patternId] {
            wait.add(load)
            return
        }
        guard let context else { return }
        let wait = GlyphWait()
        glyphWaits[patternId] = wait
        wait.add(load)
        let pattern = patterns[patternId] ?? .fileId(patternId)
        wait.disposable.set((UniqueGiftPatternGlyphs.shared.glyph(context: context, pattern: pattern) |> deliverOnMainQueue).start(next: { [weak self, weak wait] glyph in
            guard let self, let wait, self.glyphWaits[patternId] === wait else { return }
            self.glyphWaits.removeValue(forKey: patternId)
            for load in wait.loads where !load.cancelled {
                load.render(load.full, glyph: glyph.mask)
            }
            wait.loads.removeAll()
        }))
    }

    public func registerPattern(_ pattern: UniqueGiftBackgroundContent.Pattern) {
        if patterns[pattern.fileId] == nil { patterns[pattern.fileId] = pattern }
    }

    public func register(_ content: UniqueGiftBackgroundContent) -> String {
        if let pattern = content.pattern { registerPattern(pattern) }
        return Self.colorsName(content)
    }

    public func backdrop(_ content: UniqueGiftBackgroundContent, giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false) -> String {
        backdrop(content, style: .item(giftCenterY: giftCenterY, cornerRadius: cornerRadius, patternOnly: patternOnly))
    }

    public func backdrop(_ content: UniqueGiftBackgroundContent, style: UniqueGiftBackgroundStyle, fades: Bool = false) -> String {
        if let pattern = content.pattern { registerPattern(pattern) }
        let patternId = content.pattern?.fileId ?? 0
        let key = Backdrop(colors: content.colors, patternId: patternId == 0 ? nil : patternId, style: style, fades: fades)
        if let name = UniqueGiftLoomImages.names[key] {
            return name
        }
        let name = UniqueGiftLoomImages.name(content, style: style, fades: fades)
        if UniqueGiftLoomImages.names.count >= 256 {
            UniqueGiftLoomImages.names.removeAll(keepingCapacity: true)
        }
        UniqueGiftLoomImages.names[key] = name
        _ = Self.resolved(named: name, backdrop: key)
        return name
    }

    private static func colorsName(_ content: UniqueGiftBackgroundContent) -> String {
        let colors = content.colors
        let components = [colors.center, colors.edge, colors.pattern].map { String($0, radix: 16) }
        return prefix + components.joined(separator: ",") + "," + String(content.pattern?.fileId ?? 0)
    }

    public static func name(_ content: UniqueGiftBackgroundContent, style: UniqueGiftBackgroundStyle, fades: Bool = false) -> String {
        var name = colorsName(content)
        name += fades ? ",f," : ",,"
        func append(_ value: CGFloat) {
            name += ","
            if value == value.rounded(), abs(value) < 1_000_000 {
                name += String(Int(value))
            } else {
                name += "\(Double(value))"
            }
        }
        switch style {
        case let .item(giftCenterY, cornerRadius, patternOnly):
            name += "i"
            append(giftCenterY)
            append(cornerRadius)
            name += patternOnly ? ",1" : ",0"
        case let .message(patternCenterY, cornerRadius):
            name += "m"
            append(patternCenterY)
            append(cornerRadius)
        case let .header(patternCenterY):
            name += "h"
            append(patternCenterY)
        case let .profile(avatarCenter, avatarSize, defaultHeight, gradientCenter):
            name += "p"
            append(avatarCenter.x)
            append(avatarCenter.y)
            append(avatarSize)
            append(defaultHeight)
            append(gradientCenter.x)
            append(gradientCenter.y)
        }
        return name
    }

    private static func isBackdrop(_ name: String) -> Bool {
        name.hasPrefix(prefix) || name.hasPrefix(glyphPrefix)
    }

    private static func resolved(named name: String, backdrop: Backdrop? = nil) -> Resolved? {
        if let resolved = UniqueGiftLoomImages.parsed[name] {
            return resolved
        }
        guard let backdrop = backdrop ?? parse(name) else {
            return nil
        }
        if UniqueGiftLoomImages.parsed.count >= 256 {
            UniqueGiftLoomImages.parsed.removeAll(keepingCapacity: true)
        }
        let resolved = Resolved(backdrop: backdrop)
        UniqueGiftLoomImages.parsed[name] = resolved
        return resolved
    }

    private static func parse(_ name: String) -> Backdrop? {
        let parts = name.dropFirst(prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count >= 7,
              let center = UInt32(parts[0], radix: 16), let edge = UInt32(parts[1], radix: 16), let pattern = UInt32(parts[2], radix: 16),
              let patternId = Int64(parts[3]) else {
            return nil
        }
        let values = parts[6...].compactMap { Double($0).map { CGFloat($0) } }
        guard values.count == parts.count - 6 else { return nil }
        let style: UniqueGiftBackgroundStyle
        switch parts[5] {
        case "i" where values.count == 3:
            style = .item(giftCenterY: values[0], cornerRadius: values[1], patternOnly: values[2] == 1)
        case "m" where values.count == 2:
            style = .message(patternCenterY: values[0], cornerRadius: values[1])
        case "h", "hp":
            guard values.count == 1 else { return nil }
            style = .header(patternCenterY: values[0])
        case "p" where values.count == 6:
            style = .profile(avatarCenter: CGPoint(x: values[0], y: values[1]), avatarSize: values[2], defaultHeight: values[3], gradientCenter: CGPoint(x: values[4], y: values[5]))
        default:
            return nil
        }
        let colors = UniqueGiftColors(centerRGB: center, edgeRGB: edge, patternRGB: pattern)
        return Backdrop(colors: colors, patternId: patternId == 0 ? nil : patternId, style: style, fades: parts[4] == "f", patternOnly: parts[5] == "hp")
    }

    private static var cachedColorSpace: CGColorSpace?

    private static let colorSpaceObservers: (windows: [NSObjectProtocol], screens: PlatformObservation) = {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            Platform.current.application.notification(.windowDidBecomeKey),
            Platform.current.application.notification(.windowDidBecomeMain),
            Platform.current.application.notification(.windowDidChangeScreen),
            Platform.current.application.notification(.windowDidChangeBacking),
        ]
        let windows = names.map { center.addObserver(forName: $0, object: nil, queue: nil) { _ in cachedColorSpace = nil } }
        return (windows, Platform.current.screens.observeParameters { cachedColorSpace = nil })
    }()

    private static var colorSpace: CGColorSpace {
        _ = colorSpaceObservers
        if let space = cachedColorSpace {
            return space
        }
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible })
        let space = UniqueGiftBackgroundRenderer.renderColorSpace(window?.colorSpace?.cgColorSpace ?? Platform.current.screens.main?.colorSpace?.cgColorSpace)
        cachedColorSpace = space
        return space
    }

    private static func placeholder(_ key: UniqueGiftBackgroundKey) -> CGImage? {
        let geometry = key.geometry
        let scale = key.scale
        let width = Int(ceil(geometry.size.width * scale))
        let height = Int(ceil(geometry.size.height * scale))
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: key.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        let bounds = CGRect(origin: .zero, size: geometry.size)
        context.setFillColor(UniqueGiftBackgroundRenderer.color(key.colors.edge))
        if geometry.cornerRadius > 0 {
            let radius = min(geometry.cornerRadius, min(bounds.width, bounds.height) / 2)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        } else {
            context.fill(bounds)
        }
        return context.makeImage()
    }

    public func handles(_ name: String) -> Bool {
        UniqueGiftLoomImages.isBackdrop(name) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !UniqueGiftLoomImages.isBackdrop(name) && fallback?.appliesTransforms(name) == true
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !UniqueGiftLoomImages.isBackdrop(name), let fallback else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard UniqueGiftLoomImages.isBackdrop(name) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        if name.hasPrefix(Self.glyphPrefix) {
            guard let context, let id = Int64(name.dropFirst(Self.glyphPrefix.count)) else { update(nil, false); return nil }
            let glyph = (UniqueGiftPatternGlyphs.shared.glyph(context: context, pattern: patterns[id] ?? .fileId(id)) |> deliverOnMainQueue).start(next: { update($0.template, false) })
            return LoomImageRequest { glyph.dispose() }
        }
        guard let resolved = Self.resolved(named: name), size.width > 0, size.height > 0 else {
            update(nil, false)
            return nil
        }
        let backdrop = resolved.backdrop
        let space = LoomImageLoad.rasterSpace.map { UniqueGiftBackgroundRenderer.renderColorSpace($0) } ?? UniqueGiftLoomImages.colorSpace
        let keys = resolved.keys(size: size, scale: scale, space: space)
        let fades = backdrop.fades
        let full = keys.full
        var ready: (() -> Void)?
        if case .header = backdrop.style, let onHeaderReady { ready = { DispatchQueue.main.async { onHeaderReady(name) } } }
        let cachedGlyph = backdrop.patternId.flatMap { UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: $0) }
        let plain = cachedGlyph != nil ? full : keys.plain
        let cachedPlain = plain != full ? UniqueGiftBackgroundCache.shared.cachedImage(for: plain) : nil
        if cachedPlain == nil, let image = UniqueGiftBackgroundCache.shared.cachedImage(for: full) {
            update(image, fades)
            ready?()
            return nil
        }
        let load = Load(update: update, fades: fades, full: full)
        load.onReady = ready
        if let image = cachedPlain {
            update(image, fades)
            load.delivered = true
        } else if let shown = LoomImageLoad.shownImage {
            update(shown, false)
        } else if fades {
            if let image = UniqueGiftBackgroundCache.shared.image(for: plain, glyph: cachedGlyph?.mask) {
                update(image, true)
                load.delivered = true
                if plain == full { ready?(); return nil }
            }
        } else if !full.geometry.patternOnly, let placeholder = UniqueGiftLoomImages.placeholder(full) {
            update(placeholder, false)
        }
        if let patternId = backdrop.patternId, cachedGlyph == nil {
            if !load.delivered {
                load.render(plain, glyph: nil)
            }
            waitForGlyph(patternId, load)
        } else {
            load.render(full, glyph: cachedGlyph?.mask)
        }
        return LoomImageRequest {
            load.cancel()
        }
    }
}
