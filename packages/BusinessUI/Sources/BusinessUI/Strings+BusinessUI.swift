import Foundation
import Localization

enum L {
    enum business {
        static var linksTooltipSaved: String { Localization.translate(key: "Business.Links.Tooltip.Saved", hash: 0xcedc3d8801f505c1) }
        static var messageContact: String { Localization.translate(key: "Business.Message.Contact", hash: 0x65d1e59f342a6463) }
        static var messageNonContact: String { Localization.translate(key: "Business.Message.NonContact", hash: 0xa032beaf90de3a56) }
    }

    enum chatList {
        static var filterAddDone: String { Localization.translate(key: "ChatList.Filter.Add.Done", hash: 0x9c422b0e9ca9e767) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
