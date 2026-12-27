import FeatureNavigation
import LoomCore
import LoomTelegram
import Postbox
import TelegramCore

struct StoryMediaInput: Equatable {
    var items: [StoryListContextState.Item] = []
    var pinnedIds: [Int32] = [], mainPinnedIds: [Int32] = [], pinLimit = 3, isChannel = false
    var selected: Set<StoryId>?, peerReference: PeerReference?, theme: ProfileColors?
    var standalone = false, archive = false, isMy = false, albums = false, album = false, transparent = false, plain = false, loading = false

    func record(_ grid: StoryGridImages, owner: PeerId) -> Value {
        ["standalone": .bool(standalone), "transparent": .bool(transparent), "albums": .bool(albums), "isMy": .bool(isMy), "archive": .bool(archive), "album": .bool(album),
         "isChannel": .bool(isChannel), "pinnedIds": .list(mainPinnedIds.map { .int(Int($0)) }), "pinLimit": .int(pinLimit), "selecting": .bool(selected != nil),
         "selected": .record((selected ?? []).reduce(into: [:]) { $0[StoryTiles.key($1.peerId, $1.id)] = true }), "selectedImage": grid.selection(theme).map(Value.string) ?? .null,
         "loading": .bool(loading), "plain": .bool(plain),
         "theme": theme.map { Value.record(["text": $0.textColor, "grayText": $0.grayTextColor, "accent": $0.accentColor, "background": $0.backgroundColor].mapValues { .string(LoomColorHex.clampedSRGB($0)) }) } ?? .null,
         "items": grid.tiles.rows(peerReference == nil ? [] : items, album: peerReference, grid: (owner, pinnedIds))]
    }
}
