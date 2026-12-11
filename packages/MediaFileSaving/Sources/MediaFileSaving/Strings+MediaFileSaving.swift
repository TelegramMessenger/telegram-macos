import Foundation
import Localization

enum L {
    enum appUpdate {
        static var downloading: String { Localization.translate(key: "AppUpdate.Downloading", hash: 0xd799f380db6a65f3) }
    }

    enum messages {
        static var fileSavedToDownloadFolder: String { Localization.translate(key: "Messages.File.SavedToDownloadFolder", hash: 0xa7716e6a25d92165) }
        static var fileStateLocal: String { Localization.translate(key: "Messages.File.State.Local", hash: 0x2ec4353cd9b159ce) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
