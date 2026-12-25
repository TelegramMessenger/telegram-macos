import Foundation
import Localization

enum L {
    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
    }

    enum gallery {
        static var subjectNotFound: String { Localization.translate(key: "Gallery.Subject.NotFound", hash: 0xa2209c520a0a6c9a) }
    }
}
