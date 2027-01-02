import Foundation
import FoundationUtils
import LoomUI
import PlatformServices

public struct LinkPreviewMeasurement {
    public let contentSize: CGSize
    public let pictureSize: CGSize
    public let pictureFill: CGSize?
    public let isLargePicture: Bool
    public let duration: LoomCoreTextBackend.LabelLayout?

    public init(_ content: LinkPreviewContent, width: CGFloat, insets: PlatformEdgeInsets, pictureInsets: PlatformEdgeInsets, picture: CGSize?,
                previousPictureSize: CGSize, hasText: Bool, hasAction: Bool, duration label: LoomCoreTextBackend.Label? = nil,
                measureAlbum: ((CGSize) -> CGSize)? = nil, measureText: (_ width: CGFloat, _ cutout: CGSize?) -> CGSize?) {
        let limit = min(width - insets.left - insets.right, 300)
        let square = CGSize(width: limit, height: limit)
        var size = CGSize(width: limit, height: 0)
        let album = measureAlbum?(square)
        if let album {
            size.height += album.height + 6
            size.width = max(album.width, size.width)
        }

        var fitted = previousPictureSize
        var cutout: CGSize?
        let isLarge = picture != nil && content.showsLargePicture(picture)
        if let picture, isLarge {
            if content.hasStory {
                fitted = picture.aspectFitted(square)
            } else if content.isTheme || content.type == "telegram_auction" {
                fitted = picture.fitted(square)
            } else {
                fitted = picture.aspectFitted(square)
                if fitted.width < 200 { fitted = square }
            }
            size.height += fitted.height
            size.width = fitted.width
            if hasText { size.height += pictureInsets.top }
        } else if picture != nil {
            fitted = CGSize(width: 54, height: 54)
            cutout = CGSize(width: fitted.width + 16, height: fitted.height + 10)
        }

        let durationWidth = size.width
        duration = label.map { LoomCoreTextBackend.LabelLayout($0, width: durationWidth, alignment: .center) }

        if let text = measureText(size.width, cutout) {
            size.height += text.height
            if cutout != nil {
                size.height = max(fitted.height + pictureInsets.top + pictureInsets.bottom, size.height)
                size.width = limit
            } else if picture == nil {
                size.width = max(max(text.width, limit), album?.width ?? 0)
            }
        }

        if let picture {
            pictureFill = content.isTheme ? fitted : hasAction ? picture.aspectFitted(fitted) : picture.aspectFilled(square)
        } else {
            pictureFill = nil
        }
        contentSize = size
        pictureSize = fitted
        isLargePicture = isLarge
    }
}
