import InputDataUI
import Foundation; import LoomCore
import TelegramTheme
import LoomUI

enum NetworkUsageCategory: String, CaseIterable {
    case messages, photos, videos, audio, files

    var icon: LoomPixelImage {
        let asset: TelegramThemeImage
        switch self {
        case .messages: asset = .iconDataUsageMessages
        case .photos: asset = .iconDataUsagePhotos
        case .videos: asset = .iconDataUsageVideos
        case .audio: asset = .iconDataUsageAudio
        case .files: asset = .iconDataUsageFiles
        }
        return generateSettingsIcon(themeImage(asset).precomposed(flipVertical: true))
    }
}

public enum NetworkUsageLoomImages {
    public static func named(_ presentation: TelegramPresentationTheme) -> [String: () -> LoomPixelImage?] {
        let colors = presentation.colors
        let icons = presentation.icons
        var images: [String: () -> LoomPixelImage?] = [:]
        for category in NetworkUsageCategory.allCases {
            images["icon.networkUsage." + category.rawValue] = { TelegramLoomImages.flipped(category.icon) }
        }
        images["icon.networkUsage.sent"] = { TelegramVectorIcons.named("Icon_Bytes_Sent")?.cgImage(scale: System.backingScale) }
        images["icon.networkUsage.received"] = { TelegramVectorIcons.named("Icon_Bytes_Received")?.cgImage(scale: System.backingScale) }
        images["icon.networkUsage.chevronUp"] = { icons[.general_chevron_up] }
        images["icon.networkUsage.chevronDown"] = { icons[.general_chevron_down] }
        images["icon.networkUsage.clearedCheck"] = { themeImage(.iconStorageClearedCheck).precomposed(colors.greenUI) }
        return StorageUsageResources.cached(images)
    }
}
