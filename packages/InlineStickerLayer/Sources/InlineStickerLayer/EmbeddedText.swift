import Colors
import TelegramUtils
import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramMediaResources


public extension TelegramMediaFile {
    var currencySpokenText: String? {
        guard let name = (resource as? LocalBundleResource)?.name else {
            return nil
        }
        if name.hasPrefix("star_currency") {
            return L.voiceOver.commonStars
        }
        if name.hasPrefix("ton_logo") {
            return TON
        }
        return nil
    }
}

public extension InlineStickerItem {
    static func bundled(name: String, color: PlatformColor?, resize: Bool) -> InlineStickerItem {
        let file = TelegramMediaFile(fileId: .init(namespace: 0, id: arc4random64()), partialReference: nil, resource: LocalBundleResource(name: name, ext: "", color: color, resize: resize), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: [])
        return InlineStickerItem(source: .attribute(.init(fileId: file.fileId.id, file: file, emoji: clown)))
    }
}
