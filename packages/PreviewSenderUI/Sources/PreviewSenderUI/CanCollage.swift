import Foundation
import ChatHistoryModel
import TelegramCore
import TelegramTheme

func canCollagesFromUrl(_ urls: [URL], fileAttributes: (String, String, Bool, Bool) -> [TelegramMediaFileAttribute] = Sender.fileAttributes) -> Bool {
    guard !urls.isEmpty else { return false }
    var musicCount = 0
    var hasDisallowed = false
    for url in urls {
        let mime = MIMEType(url.path)
        if mime == "image/webp" { return false }
        guard mime.hasPrefix("audio/") || mime.hasPrefix("video") else { continue }
        var isMusic = false
        for attr in fileAttributes(mime, url.path, true, true) {
            switch attr {
            case .Animated:
                hasDisallowed = true
            case let .Audio(isVoice, _, _, _, _):
                if isVoice { hasDisallowed = true } else { isMusic = true }
            default:
                break
            }
        }
        if isMusic { musicCount += 1 }
    }
    return musicCount > 0 ? musicCount == urls.count : !hasDisallowed
}
