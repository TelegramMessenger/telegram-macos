import LoomCore; import Foundation
import LoomUI
import TelegramTheme

enum StorageUsageResources {
    private static func image(_ name: String) -> LoomImage {
        guard let image = TelegramVectorIcons.image(named: name) else {
            preconditionFailure("Missing storage usage image: \(name)")
        }
        return image
    }

    static func particle(for category: StorageUsageCategory) -> LoomPixelImage {
        let image: LoomImage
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

    static var storiesIcon: LoomPixelImage? {
        image("StorageStories").cgImage(scale: System.backingScale)
    }
}
