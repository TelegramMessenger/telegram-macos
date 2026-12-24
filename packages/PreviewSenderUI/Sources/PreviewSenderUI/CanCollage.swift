import Foundation
import ChatHistoryModel
import PreviewSenderRules
import TelegramCore
import TelegramTheme

func canCollagesFromUrl(_ urls: [URL], fileAttributes: (String, String, Bool, Bool) -> [TelegramMediaFileAttribute] = Sender.fileAttributes) -> Bool {
    PreviewSenderAttachmentKind.canCollage(urls.map { url -> PreviewSenderAttachmentKind in
        let mime = MIMEType(url.path)
        if mime == "image/webp" { return .sticker }
        guard mime.hasPrefix("audio/") || mime.hasPrefix("video") else { return .media }
        var isAlone = false
        for attribute in fileAttributes(mime, url.path, true, true) {
            switch attribute {
            case .Animated: isAlone = true
            case let .Audio(isVoice, _, _, _, _):
                if !isVoice { return .music }
                isAlone = true
            default: break
            }
        }
        return isAlone ? .alone : .media
    })
}
