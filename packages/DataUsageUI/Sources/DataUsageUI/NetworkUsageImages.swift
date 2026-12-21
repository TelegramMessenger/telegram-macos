import QuartzCore
import TelegramTheme
import LoomAppKit

enum NetworkUsageCategory: String, CaseIterable {
    case messages, photos, videos, audio, files

    var icon: CGImage {
        let asset: TelegramThemeImage
        switch self {
        case .messages: asset = .iconDataUsageMessages
        case .photos: asset = .iconDataUsagePhotos
        case .videos: asset = .iconDataUsageVideos
        case .audio: asset = .iconDataUsageAudio
        case .files: asset = .iconDataUsageFiles
        }
        return generateSettingsIcon(TelegramThemeHooks.shared.image(asset).precomposed(flipVertical: true))
    }

    var particle: CGImage {
        let category: StorageUsageCategory
        switch self {
        case .messages: category = .other
        case .photos: category = .photos
        case .videos: category = .videos
        case .audio: category = .music
        case .files: category = .files
        }
        return StorageUsageResources.particle(for: category)
    }
}

public enum NetworkUsageLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme, flipRows: @escaping (CGImage) -> CGImage?) -> [String: () -> CGImage?] {
        let colors = presentation.colors
        let icons = presentation.icons
        var images: [String: () -> CGImage?] = [:]
        for category in NetworkUsageCategory.allCases {
            images["icon.networkUsage." + category.rawValue] = { flipRows(category.icon) }
            images["icon.networkUsage.particle." + category.rawValue] = { category.particle }
        }
        images["icon.networkUsage.sent"] = { TelegramVectorIcons.named("Icon_Bytes_Sent")?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: System.backingScale)]) }
        images["icon.networkUsage.received"] = { TelegramVectorIcons.named("Icon_Bytes_Received")?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: System.backingScale)]) }
        images["icon.networkUsage.chevronUp"] = { icons[.general_chevron_up] }
        images["icon.networkUsage.chevronDown"] = { icons[.general_chevron_down] }
        images["icon.networkUsage.clearedCheck"] = { TelegramThemeHooks.shared.image(.iconStorageClearedCheck).precomposed(colors.greenUI) }
        return images.mapValues { make in
            var image: CGImage?
            return {
                if image == nil { image = make() }
                return image
            }
        }
    }
}
