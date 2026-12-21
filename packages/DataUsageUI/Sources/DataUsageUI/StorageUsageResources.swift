import Cocoa
import LoomAppKit
import TelegramTheme

enum StorageUsageResources {
    private static func image(_ name: String) -> NSImage {
        guard let image = TelegramVectorIcons.image(named: name) else {
            preconditionFailure("Missing storage usage image: \(name)")
        }
        return image
    }

    static func particle(for category: StorageUsageCategory) -> CGImage {
        let image: NSImage
        switch category {
        case .photos:
            image = TelegramThemeHooks.shared.image(.iconSvgParticlePhotos)
        case .videos:
            image = TelegramThemeHooks.shared.image(.iconSvgParticleVideos)
        case .files:
            image = TelegramThemeHooks.shared.image(.iconSvgParticleFiles)
        case .music:
            image = TelegramThemeHooks.shared.image(.iconSvgParticleMusic)
        case .stickers:
            image = self.image("StorageParticleStickers")
        case .avatars:
            image = self.image("StorageParticleAvatars")
        case .other, .misc, .stories:
            image = TelegramThemeHooks.shared.image(.iconSvgParticleOther)
        }
        return image.precomposed()
    }

    static var storiesIcon: CGImage? {
        image("StorageStories").cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: System.backingScale)])
    }
}
