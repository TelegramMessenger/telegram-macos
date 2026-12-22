import LoomGeometry
import LoomAppKit
import TelegramTheme

enum StorageUsageResources {
    private static func particleVector(_ name: String) -> CGImage {
        guard let image = TelegramVectorIcons.image(named: name) else {
            preconditionFailure("Missing storage usage image: \(name)")
        }
        return image.precomposed()
    }

    static func particle(for category: StorageUsageCategory) -> CGImage {
        let asset: TelegramThemeImage
        switch category {
        case .photos:
            asset = .iconSvgParticlePhotos
        case .videos:
            asset = .iconSvgParticleVideos
        case .files:
            asset = .iconSvgParticleFiles
        case .music:
            asset = .iconSvgParticleMusic
        case .stickers:
            return particleVector("StorageParticleStickers")
        case .avatars:
            return particleVector("StorageParticleAvatars")
        case .other, .misc, .stories:
            asset = .iconSvgParticleOther
        }
        return TelegramThemeHooks.shared.image(asset).precomposed()
    }

    static var storiesIcon: CGImage? {
        guard let image = TelegramVectorIcons.image(named: "StorageStories") else {
            preconditionFailure("Missing storage usage image: StorageStories")
        }
        return Platform.current.workspace.iconImage(image, scale: System.backingScale)
    }
}
