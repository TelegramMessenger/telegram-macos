import Foundation
import Localization

enum L {
    enum badge {
        static var new: String { Localization.translate(key: "Badge.New", hash: 0x9b3ca6d2ee66fb58) }
    }

    enum mark {
        static var fake: String { Localization.translate(key: "Mark.Fake", hash: 0x61f5e5e9760154f9) }
        static var scam: String { Localization.translate(key: "Mark.Scam", hash: 0x06f29d7b9d029cb4) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }
}
