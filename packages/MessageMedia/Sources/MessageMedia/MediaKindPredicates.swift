import Foundation
import TelegramCore
import Postbox

public extension Media {
    var isInstantVideo: Bool {
        if let media = self as? TelegramMediaFile {
            return media.isInstantVideo
        }
        return false
    }
    var isMusicFile: Bool {
        if let media = self as? TelegramMediaFile {
            for attr in media.attributes {
                switch attr {
                case let .Audio(isVoice, _, _, _, _):
                    return !isVoice
                default:
                    return false
                }
            }
        }
        return false
    }
}
