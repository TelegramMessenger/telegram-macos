import Foundation
import Localization

enum L {
    enum statusBar {
        static var activate: String { Localization.translate(key: "StatusBar.Activate", hash: 0x5b4099d2c34aecfd) }
        static var hide: String { Localization.translate(key: "StatusBar.Hide", hash: 0x50bf7ff1b91ab585) }
        static var quit: String { Localization.translate(key: "StatusBar.Quit", hash: 0x7e10ac13536db748) }
    }
}
