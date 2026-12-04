import Foundation
import LoomCore

struct PackInfo {
    let title: String
}

struct EmojiPackFixture {
    let info: PackInfo
    let groupEmojiPack: Bool
    let isBig: Bool
}

final class EmojiRows {
    enum Mode: String {
        case emoji, reactions, status, messageEffects
    }

    let item: Value = ["id": "1", "media": "emoji:1", "label": "Cat", "selected": ""]
    let mode: Mode
    var rows: [Value] = []

    init(_ mode: Mode) {
        self.mode = mode
    }

    func appendRow(_ value: Value, id: String, tabId: String, segmentId: Int, height: CGFloat) {
        rows.append(value)
    }
}
