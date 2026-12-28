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
            image = themeImage(.iconSvgParticlePhotos)
        case .videos:
            image = themeImage(.iconSvgParticleVideos)
        case .files:
            image = themeImage(.iconSvgParticleFiles)
        case .music:
            image = themeImage(.iconSvgParticleMusic)
        case .stickers:
            image = self.image("StorageParticleStickers")
        case .avatars:
            image = self.image("StorageParticleAvatars")
        case .other, .misc, .stories:
            image = themeImage(.iconSvgParticleOther)
        }
        return image.precomposed()
    }

    static func cached(_ images: [String: () -> LoomPixelImage?]) -> [String: () -> LoomPixelImage?] {
        images.mapValues { make in var image: LoomPixelImage?; return { if image == nil { image = make() }; return image } }
    }

    static var storiesIcon: LoomPixelImage? {
        image("StorageStories").cgImage(scale: System.backingScale)
    }
}
