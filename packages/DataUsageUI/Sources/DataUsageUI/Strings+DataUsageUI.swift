import Foundation
import Localization

enum L {
    enum storageUsage {
        static var mediaVideoMessage: String { Localization.translate(key: "StorageUsage.Media.VideoMessage", hash: 0x4a1797155cf0869d) }
        static var mediaVoice: String { Localization.translate(key: "StorageUsage.Media.Voice", hash: 0x84e36909c9065a67) }
    }
}
