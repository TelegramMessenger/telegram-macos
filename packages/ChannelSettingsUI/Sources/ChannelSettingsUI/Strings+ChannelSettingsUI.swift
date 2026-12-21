import Foundation
import Localization

enum L {
    enum discussionController {
        static var channelTitle: String { Localization.translate(key: "DiscussionController.Channel.Title", hash: 0xd7f70813ee0a0c14) }
        static var groupTitle: String { Localization.translate(key: "DiscussionController.Group.Title", hash: 0xc6d409b6720dfc0d) }
    }

    enum welcomeMessage {
        static func limitReached(_ p1: Int) -> String { Localization.translate(key: "WelcomeMessage.LimitReached", hash: 0xb6eaa1d00dd23ac7, [p1]) }
    }
}
