import Foundation
import Localization

enum L {
    enum inputFormatter {
        static var textHeader: String { Localization.translate(key: "InputFormatter.Text.Header", hash: 0x36c541b32bf3b027) }
        static var textPlaceholder: String { Localization.translate(key: "InputFormatter.Text.Placeholder", hash: 0x9cb09cf93ab29018) }
        static var urlHeader: String { Localization.translate(key: "InputFormatter.URL.Header", hash: 0x7c7221f6ae2856dd) }
        static var urlPlaceholder: String { Localization.translate(key: "InputFormatter.URL.Placeholder", hash: 0x44f221e0af05dea9) }
    }

    enum inputPasswordController {
        static var errorWrongPassword: String { Localization.translate(key: "InputPasswordController.Error.WrongPassword", hash: 0x3af8b0524dbe79a6) }
        static var placeholder: String { Localization.translate(key: "InputPasswordController.Placeholder", hash: 0xe49ba1b330ece088) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum url {
        static func linkOnlyAllowed(_ p1: String) -> String { Localization.translate(key: "URL.Link.OnlyAllowed", hash: 0x760814214ff01921, [p1]) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
    }
}
