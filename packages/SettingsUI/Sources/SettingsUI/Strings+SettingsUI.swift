import Foundation
import Localization

enum L {
    enum loomDeveloper {
        static var title: String { Localization.translate(key: "LoomDeveloper.Title", hash: 0x2e1816b242968350) }
        static func toolsOpenFolder(_ p1: String) -> String { Localization.translate(key: "LoomDeveloper.ToolsOpenFolder", hash: 0x187d540ae3f65e71, [p1]) }
    }
}
