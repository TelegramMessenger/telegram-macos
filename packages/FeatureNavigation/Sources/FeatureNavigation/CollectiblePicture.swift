import Foundation
import LoomApp
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramTheme

extension CollectibleContent {
    public func image(style: CollectibleStyle, size: CGSize, scale: CGFloat, patternImage: LoomPixelImage?, revision: Int) -> Signal<LoomPixelImage?, NoError> {
        let name = UniqueGiftLoomImages.name(self, style: style)
        let picture = CollectiblePicture(name: name, size: size, scale: scale, space: LoomRasterSpace.sRGB,
            glyphId: pattern?.fileId, artworkRevision: revision)
        return picture.image(glyph: patternImage)
    }
}

struct CollectiblePicture: Hashable {
    let name: String
    let size: CGSize
    let scale: CGFloat
    let space: LoomColorSpace
    var glyphId: Int64?
    var artworkRevision: Int?

    private static let queue = Queue(name: "org.telegram.collectiblePictures", qos: .userInitiated)

    func plain(placeholder: Bool = false) -> Self {
        guard glyphId != nil || placeholder else { return self }
        var parts = name.components(separatedBy: ",")
        parts[3] = "0"
        if placeholder { parts[0] = UniqueGiftLoomImages.prefix + parts[1] }
        return Self(name: parts.joined(separator: ","), size: size, scale: scale, space: space, artworkRevision: artworkRevision)
    }

    func image(glyph: LoomPixelImage?) -> Signal<LoomPixelImage?, NoError> {
        let key = glyph == nil ? plain() : self
        if let cached = CollectiblePictureCache.shared.value(forKey: key) { return .single(cached) }
        return Signal<Void, NoError>.single(())
        |> deliverOn(Self.queue)
        |> map {
            CollectiblePictureCache.shared.image(for: key) {
                key.render(glyph: key.artworkRevision == nil ? glyph : glyph.map(UniqueGiftPatternGlyphs.template))
            }
        }
        |> deliverOnMainQueue
    }

    func render(glyph: LoomPixelImage?) -> LoomPixelImage? {
        guard let w = UInt16(exactly: (size.width * scale).rounded(.up)),
              let h = UInt16(exactly: (size.height * scale).rounded(.up)), w > 0, h > 0 else { return nil }
        var images: [String: LoomPixelImage] = [:]
        if let glyph, let glyphId { images[UniqueGiftLoomImages.glyphPrefix + String(glyphId)] = glyph }
        return LoomArtwork.drawing("collectible.backdrop", bundle: .module,
            state: ["width": .double(Double(size.width)), "height": .double(Double(size.height)), "name": .string(name)],
            size: size, images: images, scale: scale, space: space)
    }
}

typealias CollectiblePictureCache = MemoryCache<CollectiblePicture, LoomPixelImage>

extension MemoryCache where Key == CollectiblePicture, Value == LoomPixelImage {
    static let shared = CollectiblePictureCache(maximumCost: 16 * 1024 * 1024, idleTimeout: 5.0 * 60.0, unusedTimeout: 60.0, isHeld: isHeldElsewhere, expiresOnUse: false, keepsOversized: true, sweepInterval: 30.0, sweepLeeway: .seconds(3), sweepQueue: DispatchQueue(label: "org.telegram.collectiblePictureCache.sweep", qos: .utility), clock: { Date.timeIntervalSinceReferenceDate })

    func image(for key: Key, render: () -> Value?) -> Value? {
        if let image = value(forKey: key) { return image }
        guard let image = render() else { return nil }
        insert(image, forKey: key, cost: image.bytesPerRow * image.height, replacing: key.plain())
        return image
    }
}

func isHeldElsewhere<Image: AnyObject>(_ image: inout Image?) -> Bool {
    let reference = { [weak image = image] in image }
    image = nil
    image = reference()
    return image != nil
}
