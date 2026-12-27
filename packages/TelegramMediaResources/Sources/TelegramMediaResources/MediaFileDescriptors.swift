import TelegramCore
import Postbox

public extension TelegramMediaFile {
    var customEmojiText:String? {
        for attr in attributes {
            if case let .CustomEmoji(_, _, alt, _) = attr {
                return alt
            }
        }
        return nil
    }
    
    var musicText: (String, String) {
        for case let .Audio(_, _, title, performer, _) in attributes where title?.isEmpty == false || performer?.isEmpty == false {
            return (title ?? fileName ?? "", performer ?? "")
        }
        return (fileName ?? "", "")
    }

    var shownFileName: String {
        fileName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown.file"
    }
}
