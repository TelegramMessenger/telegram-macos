import Foundation
import Localization

enum L {
    enum callCaptions {
        static func sessionDownloading(_ p1: String) -> String { Localization.translate(key: "CallCaptions.Session.Downloading", hash: 0x190f2a744b11f9fe, [p1]) }
        static var sessionFailed: String { Localization.translate(key: "CallCaptions.Session.Failed", hash: 0xffa79a2a60a1648e) }
        static var sessionPreparing: String { Localization.translate(key: "CallCaptions.Session.Preparing", hash: 0xb580931a3a88ae24) }
        static var sessionUnavailable: String { Localization.translate(key: "CallCaptions.Session.Unavailable", hash: 0x94c502cfbf9a646a) }
    }
}
