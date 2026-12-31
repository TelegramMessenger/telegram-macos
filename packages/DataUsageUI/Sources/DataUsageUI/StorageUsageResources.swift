import LoomApp; import Foundation
import TelegramTheme

enum StorageUsageResources {
    static func particle(for category: StorageUsageCategory) -> LoomPixelImage {
        let icon: TelegramThemeImage
        switch category {
        case .photos: icon = .iconSvgParticlePhotos
        case .videos: icon = .iconSvgParticleVideos
        case .files: icon = .iconSvgParticleFiles
        case .music: icon = .iconSvgParticleMusic
        case .other, .misc, .stories: icon = .iconSvgParticleOther
        case .stickers, .avatars:
            let name = category == .stickers ? "StorageParticleStickers" : "StorageParticleAvatars"
            guard let image = TelegramVectorIcons.image(named: name) else {
                preconditionFailure("Missing storage usage image: \(name)")
            }
            return image.precomposed()
        }
        return themeImage(icon).precomposed()
    }

    static func cached(_ images: [String: () -> LoomPixelImage?]) -> [String: () -> LoomPixelImage?] {
        images.mapValues { make in var image: LoomPixelImage?; return { if image == nil { image = make() }; return image } }
    }

    static var storiesIcon: LoomPixelImage? {
        guard let image = TelegramVectorIcons.image(named: "StorageStories") else {
            preconditionFailure("Missing storage usage image: StorageStories")
        }
        return image.cgImage(scale: System.backingScale)
    }
}
