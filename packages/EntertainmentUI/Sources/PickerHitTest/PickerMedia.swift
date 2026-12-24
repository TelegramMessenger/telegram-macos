package let stickerPanelPrefix = "stickerPanel:"
package let stickerCellPrefix = stickerPanelPrefix + "c:"

package enum StickerGridSource<File, Category, Pending> {
    case file(File)
    case emoji(Int64)
    case category(Category)
    case loading(Pending)

    package static func media(_ name: String, categories: [String: Category],
                              lookup: ((String, String, String) -> (file: File?, emoji: Int64?, pending: Pending?)?)?) -> Self? {
        guard name.hasPrefix(stickerPanelPrefix) else { return nil }
        let parts = name.dropFirst(stickerPanelPrefix.count).split(separator: ":")
        guard parts.count >= 2 else { return nil }
        if parts[0] == "g" { return categories[String(parts[1])].map(Self.category) }
        guard parts.count == 3, let asset = lookup?(String(parts[0]), String(parts[1]), String(parts[2])) else { return nil }
        return asset.file.map(Self.file) ?? asset.emoji.map(Self.emoji) ?? asset.pending.map(Self.loading)
    }

    package static func action(_ name: String, menu: (name: String, source: Self)?, visible: @autoclosure () -> File?,
                               media: @autoclosure () -> Self?) -> Self? {
        if let menu, menu.name == name { return menu.source }
        if let file = visible() { return .file(file) }
        return media()
    }
}

package struct StickerPlaybackKey: Hashable {
    let category: Bool
    let liteStickers: Bool
    let liteEmoji: Bool

    package init(category: Bool, liteStickers: Bool, liteEmoji: Bool) {
        self.category = category
        self.liteStickers = liteStickers
        self.liteEmoji = liteEmoji
    }
}

package struct StickerPlayback<Animation> {
    package let animation: Animation
    private let attached: [[Bool]]

    package init?(animation: Animation, attached: [[Bool]]) {
        guard attached.count == 2, attached.allSatisfy({ $0.count == 2 }) else { return nil }
        self.animation = animation
        self.attached = attached
    }

    package func allows(windowAttached: Bool, visible: Bool) -> Bool {
        attached[windowAttached ? 1 : 0][visible ? 1 : 0]
    }
}

package struct PickerPreviewPlan<Player> {
    package enum Reference: String {
        case savedGif, stickerPack, emojiOrStickerPack
    }

    package let reference: Reference
    private let requiresPack: Bool
    package let cellAnchor: Bool
    private let players: [Player?]

    package init?(reference: Reference, requiresPack: Bool, cellAnchor: Bool, players: [Player?]) {
        guard players.count == 32 else { return nil }
        self.reference = reference
        self.requiresPack = requiresPack
        self.cellAnchor = cellAnchor
        self.players = players
    }

    package func target<Pack>(videoSticker: Bool, webm: Bool, animated: Bool, customEmoji: Bool, staticSticker: Bool,
                              emojiPack: @autoclosure () -> Pack?, stickerPack: @autoclosure () -> Pack?) -> (player: Player, pack: Pack?)? {
        let flags = (videoSticker ? 1 : 0) | (webm ? 2 : 0) | (animated ? 4 : 0) | (customEmoji ? 8 : 0) | (staticSticker ? 16 : 0)
        guard let player = players[flags] else { return nil }
        if reference == .savedGif { return (player, nil) }
        let emoji = reference == .emojiOrStickerPack ? emojiPack() : nil
        let pack = emoji ?? stickerPack()
        guard !requiresPack || pack != nil else { return nil }
        return (player, pack)
    }
}
