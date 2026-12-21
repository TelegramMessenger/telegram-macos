import Foundation
import Localization

enum L {
    enum input {
        static var quoteCollapsed: String { Localization.translate(key: "Input.Quote.Collapsed", hash: 0x151552785cc0ecf7) }
        static var quoteExpanded: String { Localization.translate(key: "Input.Quote.Expanded", hash: 0x93080e173bf90266) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum previewSender {
        static var commentPlaceholder: String { Localization.translate(key: "PreviewSender.CommentPlaceholder", hash: 0xfbc00381762d241d) }
    }

    enum search {
        static var separatorRecent: String { Localization.translate(key: "Search.Separator.Recent", hash: 0x838383040b871d23) }
    }

    enum statusBar {
        static var activate: String { Localization.translate(key: "StatusBar.Activate", hash: 0x5b4099d2c34aecfd) }
        static var hide: String { Localization.translate(key: "StatusBar.Hide", hash: 0x50bf7ff1b91ab585) }
        static var quit: String { Localization.translate(key: "StatusBar.Quit", hash: 0x7e10ac13536db748) }
    }
}
