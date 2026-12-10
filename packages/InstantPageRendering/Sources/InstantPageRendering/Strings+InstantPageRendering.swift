import Foundation
import Localization

enum L {
    enum chat {
        static var unsupportedBlockInfo: String { Localization.translate(key: "Chat.Unsupported.BlockInfo", hash: 0x64663ef40761b31e) }
        static var unsupportedBlockTitle: String { Localization.translate(key: "Chat.Unsupported.BlockTitle", hash: 0x2d72d28dcd23d9f4) }
        static var unsupportedUpdate: String { Localization.translate(key: "Chat.Unsupported.Update", hash: 0x12b5c985e0d3a88f) }
    }
}
