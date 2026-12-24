import Foundation
import FoundationUtils
import LoomUI
import Strings

public struct LinkPreviewContent {
    public enum Attribute {
        case stickerPack, giftCollection, aiTextStyle, starGift, giftAuction, other
    }

    public var type: String?
    public var website: String?
    public var text: String?
    public var attributes: [Attribute]
    public var hasInstantPage: Bool
    public var hasStory: Bool
    public var isLoadingStory: Bool
    public var isTheme: Bool
    public var forcesLargePicture: Bool?
    public var prefersLargePicture: Bool?

    public init(type: String? = nil, website: String? = nil, text: String? = nil, attributes: [Attribute] = [], hasInstantPage: Bool = false,
                hasStory: Bool = false, isLoadingStory: Bool = false, isTheme: Bool = false, forcesLargePicture: Bool? = nil, prefersLargePicture: Bool? = nil) {
        self.type = type
        self.website = website
        self.text = text
        self.attributes = attributes
        self.hasInstantPage = hasInstantPage
        self.hasStory = hasStory
        self.isLoadingStory = isLoadingStory
        self.isTheme = isTheme
        self.forcesLargePicture = forcesLargePicture
        self.prefersLargePicture = prefersLargePicture
    }

    public func pictureSize(image: CGSize?, hasFile: Bool, file: CGSize?, hasAlbum: Bool, hasGradientWallpaper: Bool) -> CGSize? {
        var size = hasAlbum ? nil : image
        for attribute in attributes {
            switch attribute {
            case .stickerPack, .giftCollection, .aiTextStyle: size = CGSize(width: 50, height: 50)
            case .starGift: size = CGSize(width: 70, height: 70)
            case .giftAuction: size = CGSize(width: 150, height: 150)
            case .other: break
            }
        }
        if hasFile, !hasAlbum {
            if let file {
                size = file
            } else if isTheme {
                size = CGSize(width: 200, height: 200)
            }
        } else if isTheme {
            size = CGSize(width: 260, height: 260)
        }
        if hasGradientWallpaper { size = CGSize(width: 200, height: 200) }
        if isLoadingStory { size = CGSize(width: 9, height: 16) }
        return size
    }

    public func showsLargePicture(_ picture: CGSize?) -> Bool {
        if isLoadingStory { return true }
        for attribute in attributes {
            switch attribute {
            case .stickerPack: return false
            case .giftAuction: return true
            default: break
            }
        }
        if let forcesLargePicture { return forcesLargePicture }
        if type == "telegram_ad" { return prefersLargePicture ?? false }
        if type == "telegram_background" || type == "telegram_theme" { return true }
        let site = website?.lowercased()
        if let type, type == "photo" || type == "video" || site == "instagram" || site == "twitter" || hasInstantPage || text == nil {
            if let picture, picture.width < 200 { return false }
            return type != "telegram_user"
        }
        return text?.trimmed.isEmpty ?? true
    }
}
