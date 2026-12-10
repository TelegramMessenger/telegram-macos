import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum context {
        static var copyPaidMediaRestricted: String { Localization.translate(key: "Context.CopyPaidMedia.Restricted", hash: 0xd1de4482bec71f95) }
    }

    enum copyRestricted {
        static var channel: String { Localization.translate(key: "CopyRestricted.Channel", hash: 0x5c1ef280629e328f) }
        static var chat: String { Localization.translate(key: "CopyRestricted.Chat", hash: 0x2842cca075dd6a58) }
        static var group: String { Localization.translate(key: "CopyRestricted.Group", hash: 0x790db0039f35e3df) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }
}
