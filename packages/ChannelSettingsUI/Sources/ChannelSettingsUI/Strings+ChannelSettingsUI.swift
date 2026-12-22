import Foundation
import Localization

enum L {
    enum welcomeMessage {
        static func limitReached(_ p1: Int) -> String { Localization.translate(key: "WelcomeMessage.LimitReached", hash: 0xb6eaa1d00dd23ac7, [p1]) }
    }
}
