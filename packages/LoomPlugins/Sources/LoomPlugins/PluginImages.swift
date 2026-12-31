import Foundation
import LoomApp; import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
#if !canImport(CoreGraphics)
import Colors
#endif

public enum LoomPluginImageHandle {
    case avatar(TelegramReadPeerID)
    case photo(TelegramReadMessageID)
    case giftSticker(Int64)

    init?(_ key: String) {
        if let peer = TelegramReadPeerID(key) {
            self = .avatar(peer)
        } else if key.hasPrefix("photo:"), let message = TelegramReadMessageID(String(key.dropFirst(6))) {
            self = .photo(message)
        } else if key.hasPrefix("sticker:gift:"), let id = Int64(key.dropFirst(13)),
                  id > 0, key == "sticker:gift:\(id)" {
            self = .giftSticker(id)
        } else {
            return nil
        }
    }

    public var key: String {
        switch self {
        case let .avatar(peer): return peer.string
        case let .photo(message): return "photo:" + message.string
        case let .giftSticker(id): return "sticker:gift:\(id)"
        }
    }

    public var form: LoomPluginImageForm {
        switch self {
        case .avatar: return Self.forms[0]
        case .photo: return Self.forms[1]
        case .giftSticker: return Self.forms[2]
        }
    }

    public static let forms: [LoomPluginImageForm] = [
        LoomPluginImageForm(name: "avatar", handle: "<peer id>", shows: "the avatar of that user, bot, group or channel",
                            carriedBy: "any PeerID field", anyOf: ["chats.read", "messages.read", "profile.read", "contacts.read"]),
        LoomPluginImageForm(name: "photo", handle: "photo:<message id>", shows: "the photo attached to that message",
                            carriedBy: "Media.image of a message photo, or \"photo:\" + Message.id", anyOf: ["messages.read"]),
        LoomPluginImageForm(name: "giftSticker", handle: "sticker:gift:<gift id>", shows: "the sticker of a Star Gift",
                            carriedBy: "Gift.media.image", anyOf: ["gifts.read"])
    ]

    public static let maxPixelSize = LoomPluginImages.maxHostPixelDimension
    public static let missing = "video, file and document thumbnails, custom emoji, stickers other than gift stickers, story media and wallpapers"
}

public struct LoomPluginImageForm {
    public let name: String
    public let handle: String
    public let shows: String
    public let carriedBy: String
    public let anyOf: [String]
}

public enum LoomPluginAssetImages {
    public static let formats = ["png", "jpg", "jpeg"]
    public static let maxBytes = LoomPluginLimits.assetImageBytes
    public static let maxPixelSize = LoomPluginLimits.assetImagePixelDimension
    public static let maxTotalPixels = LoomPluginImages.maxTotalPixels
}

public protocol LoomPluginHostImageProvider: AnyObject {
    func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int, update: @escaping (LoomPixelImage?) -> Void, completion: @escaping () -> Void) -> LoomImageRequest?
}

public enum LoomPluginImageDecoding {
    public enum Format {
        case png
        case jpeg

        fileprivate func accepts(_ data: Data) -> Bool {
            guard data.count <= LoomPluginAssetImages.maxBytes else { return false }
            switch self {
            case .png: return data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
            case .jpeg: return data.starts(with: [0xff, 0xd8, 0xff])
            }
        }
    }

    public static var isolatedDecode: ((Data, Format, @escaping (LoomPixelImage?) -> Void) -> LoomImageRequest?)?
}

final class LoomPluginImages: LoomImageSource {
    static let maxHostPixelDimension = LoomPluginLimits.hostImagePixelDimension
    static let maxTotalPixels = LoomPluginLimits.imagePixelsPerView

    private let files: [String: Data]
    private weak var hostProvider: LoomPluginHostImageProvider?
    private let canSeePeer: (String) -> Bool
    private let allows: (String) -> Bool
    private var cache: [String: LoomPixelImage] = [:]
    private var previews: Set<String> = []
    private var pixels = 0

    init(files: [String: Data], hostProvider: LoomPluginHostImageProvider? = nil,
         canSeePeer: @escaping (String) -> Bool = { _ in false }, allows: @escaping (String) -> Bool = { _ in false }) {
        self.files = files; self.hostProvider = hostProvider; self.canSeePeer = canSeePeer; self.allows = allows
    }

    func handles(_ name: String) -> Bool {
        imageAsset(named: name) != nil || (hostProvider != nil && LoomPluginImageHandle(name) != nil)
    }

    private func imageAsset(named name: String) -> (Data, LoomPluginImageDecoding.Format)? {
        guard !name.contains("/"), let data = files["assets/" + name] else { return nil }
        let ext = (name as NSString).pathExtension
        guard let format: LoomPluginImageDecoding.Format = ext == "png" ? .png : (ext == "jpg" || ext == "jpeg" ? .jpeg : nil) else { return nil }
        return format.accepts(data) ? (data, format) : nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard LoomPlatform.supportsUntrustedContent else { update(nil, false); return nil }
        if let (data, format) = imageAsset(named: name) {
            if let image = cache[name] { update(image, false); return nil }
            guard pixels < Self.maxTotalPixels, let decode = LoomPluginImageDecoding.isolatedDecode else { update(nil, false); return nil }
            return decode(data, format) { [weak self] image in
                onMain { self?.deliver(image, named: name, maximum: LoomPluginAssetImages.maxPixelSize, update: update) }
            }
        }
        guard let hostProvider, let handle = LoomPluginImageHandle(name), isAuthorized(handle) else { update(nil, false); return nil }
        if let image = cache[name] {
            update(image, false)
            if size == .zero || !previews.contains(name) { return nil }
        }
        let pixels = max(size.width, size.height) * max(1, scale)
        let targetMax = pixels.isFinite ? Int(ceil(min(CGFloat(Self.maxHostPixelDimension), max(16, pixels)))) : Self.maxHostPixelDimension
        var last: LoomPixelImage?
        return hostProvider.loadHostImage(handle, maxPixelSize: targetMax, update: { [weak self] image in
            onMain { last = self?.deliver(image, named: name, maximum: Self.maxHostPixelDimension, handle: handle, update: update) }
        }, completion: { [weak self] in
            onMain { if let self, let last, last === self.cache[name] { self.previews.remove(name) } }
        })
    }

    @discardableResult
    private func deliver(_ image: LoomPixelImage?, named name: String, maximum: Int, handle: LoomPluginImageHandle? = nil, update: (LoomPixelImage?, Bool) -> Void) -> LoomPixelImage? {
        if let handle, !isAuthorized(handle) { update(nil, false); return nil }
        let cached = cache[name]
        if let cached, !previews.contains(name) { update(cached, false); return nil }
        let used = pixels - (cached.map { $0.width * $0.height } ?? 0)
        let bounded = handle == nil ? image : image.flatMap { Self.downscale($0, maxDimension: maximum) }
        guard let bounded, (1...maximum).contains(bounded.width), (1...maximum).contains(bounded.height),
              bounded.width * bounded.height <= Self.maxTotalPixels - used else { update(cached, false); return nil }
        pixels = used + bounded.width * bounded.height
        cache[name] = bounded
        if handle != nil { previews.insert(name) }
        update(bounded, false)
        return bounded
    }

    private func isAuthorized(_ handle: LoomPluginImageHandle) -> Bool {
        guard handle.form.anyOf.contains(where: allows) else { return false }
        switch handle {
        case let .avatar(peer): return canSeePeer(peer.string)
        case let .photo(message): return canSeePeer(message.peer.string)
        case .giftSticker: return true
        }
    }

    static func downscale(_ image: LoomPixelImage, maxDimension: Int) -> LoomPixelImage? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        if w <= maxDimension && h <= maxDimension { return image }
        return bitmap(image, maxDimension: maxDimension)
    }

    static func bitmap(_ image: LoomPixelImage, maxDimension: Int, colorSpace: PlatformColorSpace? = nil) -> LoomPixelImage? {
        let longest = max(image.width, image.height)
        let ratio = min(1, Double(maxDimension) / Double(longest))
        let newW = max(1, Int((Double(image.width) * ratio).rounded()))
        let newH = max(1, Int((Double(image.height) * ratio).rounded()))
        return Platform.current.image(image)?.pixels(width: newW, height: newH, colorSpace: colorSpace)
            .flatMap { PlatformImage(width: newW, height: newH, pixels: $0) }
            .flatMap(native)
    }

    static func native(_ image: PlatformImage) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        return Platform.current.nativeImage(image, as: LoomPixelImage.self)
        #else
        return image.cgImage
        #endif
    }
}

final class LoomPluginModels: LoomModelAssetSource {
    let modelAssetScope: String
    private let models: [String: Data]
    private let allowed: () -> Bool

    init(scope: String, models: [String: Data], allowed: @escaping () -> Bool) {
        self.modelAssetScope = scope
        self.models = models
        self.allowed = allowed
    }

    func modelPayloadData(named name: String) -> Data? {
        guard allowed() else { return nil }
        let trimmed = name.hasPrefix("assets/") ? String(name.dropFirst("assets/".count)) : name
        guard LoomPluginManifest.path("assets/" + trimmed) else { return nil }
        return models[trimmed]
    }
}

final class LoomPluginSounds: LoomAudioAssetSource {
    let audioAssetScope: String
    private let sounds: [String: Data]
    private let stems: [String: String]
    private let allowed: () -> Bool

    init(scope: String, sounds: [String: Data], allowed: @escaping () -> Bool) {
        self.audioAssetScope = scope
        self.sounds = sounds
        var stems: [String: String] = [:]
        var ambiguous = Set<String>()
        for name in sounds.keys {
            let stem = (name as NSString).deletingPathExtension
            if stems[stem] != nil { ambiguous.insert(stem) }
            stems[stem] = name
        }
        for stem in ambiguous { stems.removeValue(forKey: stem) }
        self.stems = stems
        self.allowed = allowed
    }

    var audioAllowed: Bool { allowed() }

    func audioPayloadData(named name: String) -> Data? {
        guard allowed() else { return nil }
        let trimmed = name.hasPrefix("assets/") ? String(name.dropFirst("assets/".count)) : name
        guard LoomPluginManifest.path("assets/" + trimmed) else { return nil }
        return sounds[trimmed] ?? stems[trimmed].flatMap { sounds[$0] }
    }
}

final class LoomPluginSettingsImages: LoomImageSource {
    private weak var registry: LoomPluginRegistry?
    private let prefix = "plugin-icon:"

    init(registry: LoomPluginRegistry) {
        self.registry = registry
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1)
        guard LoomPlatform.supportsUntrustedContent, handles(name), parts.count == 2,
              let bytes = registry?.icon(String(parts[0]), digest: String(parts[1])),
              LoomPluginImageDecoding.Format.png.accepts(bytes), let decode = LoomPluginImageDecoding.isolatedDecode else {
            update(nil, false)
            return nil
        }
        return decode(bytes, .png) { image in update(image, false) }
    }
}
