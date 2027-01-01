import Foundation
import LoomApp
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import LoomUI

public final class UniqueGiftLoomImages: LoomLayeredImageSource {
    public static func clearCache() { CollectiblePictureCache.shared.removeAll() }

    public var onPatternLoaded: ((String, Bool) -> Void)?
    static let prefix = "uniqueGiftBackdrop:"
    static let glyphPrefix = "uniqueGiftGlyph:"

    private let glyph: (CollectibleContent.Pattern) -> Signal<LoomPixelImage, NoError>?
    public let fallback: LoomImageSource?
    private var patterns: [Int64: CollectibleContent.Pattern] = [:]

    public convenience init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil) {
        self.init(fallback: fallback) { [weak context] pattern in context.map { UniqueGiftPatternGlyphs.shared.glyph(context: $0, pattern: pattern) } }
    }

    init(fallback: LoomImageSource? = nil, glyph: @escaping (CollectibleContent.Pattern) -> Signal<LoomPixelImage, NoError>?) {
        self.fallback = fallback
        self.glyph = glyph
    }

    public func registerPattern(_ pattern: CollectibleContent.Pattern) {
        if patterns[pattern.fileId] == nil { patterns[pattern.fileId] = pattern }
    }

    public func backdrop(_ content: CollectibleContent, style: CollectibleStyle? = nil, fades: Bool = false) -> String {
        if let pattern = content.pattern { registerPattern(pattern) }
        return Self.name(content, style: style, fades: fades)
    }

    public static func name(_ content: CollectibleContent, style: CollectibleStyle?, fades: Bool = false) -> String {
        let colors = content.colors
        let components = [colors.center, colors.edge, colors.pattern].map { String($0, radix: 16) }
        var name = prefix + components.joined(separator: ",") + "," + String(content.pattern?.fileId ?? 0)
        guard let style else { return name }
        let parts = style.parts
        name += (fades ? ",f," : ",,") + parts.kind
        for value in parts.values {
            if value == value.rounded(), abs(value) < 1_000_000 {
                name += ",\(Int(value))"
            } else {
                name += ",\(Double(value))"
            }
        }
        if case .item = style { name += parts.patternOnly ? ",1" : ",0" }
        return name
    }

    public func owns(_ name: String) -> Bool { name.hasPrefix(Self.prefix) || name.hasPrefix(Self.glyphPrefix) }

    public func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.glyphPrefix) {
            guard let id = Int64(name.dropFirst(Self.glyphPrefix.count)) else { update(nil, false); return nil }
            guard let glyph = glyph(patterns[id] ?? .fileId(id)) else { update(nil, false); return nil }
            let answer = glyph |> map(Optional.some) |> then(.single(nil)) |> take(1)
            let load = (answer |> deliverOnMainQueue).start(next: { update($0, false) })
            return LoomImageRequest { load.dispose() }
        }
        let parts = name.dropFirst(Self.prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard size.width > 0, size.height > 0, parts.count >= 7, let id = Int64(parts[3]),
              ["i": 9, "m": 8, "h": 7, "hp": 7, "p": 12][String(parts[5])] == parts.count,
              parts.prefix(3).allSatisfy({ UInt32($0, radix: 16) != nil }),
              parts.dropFirst(6).allSatisfy({ Double($0)?.isFinite == true }) else {
            update(nil, false)
            return nil
        }
        let full = CollectiblePicture(name: name, size: size, scale: scale, space: LoomImageLoad.rasterSpace ?? LoomRasterSpace.sRGB, glyphId: id == 0 ? nil : id)
        let fades = parts[4] == "f"
        let header = parts[5] == "hp" && id != 0
        if let ready = CollectiblePictureCache.shared.value(forKey: full) {
            update(ready, fades)
            if header { onPatternLoaded?(name, true) }
            return nil
        }
        let cached = full.glyphId.flatMap { UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: $0) }
        let patternOnly = parts[5] == "hp" || (parts[5] == "i" && parts[8] == "1")
        var pictures = full.image(glyph: cached)
        if !header, let shown = LoomImageLoad.shownImage, cached == nil { update(shown, false) }
        else if !fades && !patternOnly && cached == nil && CollectiblePictureCache.shared.value(forKey: full.plain()) == nil {
            pictures = full.plain(placeholder: true).image(glyph: nil) |> then(pictures)
        }
        if id != 0, cached == nil {
            let glyph = glyph(patterns[id] ?? .fileId(id)) ?? .complete()
            let drawn = glyph |> mapToSignal { full.image(glyph: $0) }
            let plain = pictures |> filter { _ in UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: id) == nil }
            pictures = header ? (drawn |> then(.single(nil)) |> take(1)) : (plain |> then(drawn))
        }
        let load = pictures.start(next: { [weak self] image in
            update(image, fades)
            if header { self?.onPatternLoaded?(name, image != nil) }
        })
        return LoomImageRequest { load.dispose() }
    }
}
