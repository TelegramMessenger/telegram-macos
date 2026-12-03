import Foundation
import Localization

enum L {
    enum chatTitle {
        static var businessAwayMessages: String { Localization.translate(key: "ChatTitle.Business.AwayMessages", hash: 0x2070fb076bd4e729) }
        static var businessGreetingMessages: String { Localization.translate(key: "ChatTitle.Business.GreetingMessages", hash: 0xf6b1ad578d4face6) }
    }

    enum forward {
        static var toSavedMessages: String { Localization.translate(key: "Forward.ToSavedMessages", hash: 0x95fee0d6f653b070) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum welcomeMessage {
        static var title: String { Localization.translate(key: "WelcomeMessage.Title", hash: 0xf977f2e5c58366b6) }
    }
}
