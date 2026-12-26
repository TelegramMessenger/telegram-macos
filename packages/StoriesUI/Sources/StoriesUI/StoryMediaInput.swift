import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

enum StoryMediaInput {
    enum Collection {
        case all(selected: Bool)
        case album(id: Int64, title: String, selected: Bool)

        var record: Value {
            switch self {
            case let .all(selected):
                return .record(["id": .int(-1), "kind": .string("all"), "title": .string(""), "selected": .bool(selected)])
            case let .album(id, title, selected):
                return .record(["id": .int(Int(id)), "kind": .string("album"), "title": .string(title), "selected": .bool(selected)])
            }
        }
    }

    static func panelRecord(selection: [Int32], archived: Bool, onStage: Bool, access: Bool, selectedCollection: Int64, itemCount: Int?, pinnedIds: [Int32], pinLimit: Int, isChannel: Bool, ink: String?, tint: String?) -> Value {
        .record([
            "selection": .list(selection.map { .int(Int($0)) }),
            "archived": .bool(archived),
            "onStage": .bool(onStage),
            "access": .bool(access),
            "selectedCollection": .int(Int(selectedCollection)),
            "itemCount": itemCount.map(Value.int) ?? .null,
            "pinnedIds": .list(pinnedIds.map { .int(Int($0)) }),
            "pinLimit": .int(pinLimit),
            "isChannel": .bool(isChannel),
            "ink": ink.map(Value.string) ?? .null,
            "tint": tint.map(Value.string) ?? .null,
        ])
    }

    static func barRecord(selecting: Bool, archived: Bool, itemCount: Int?) -> Value {
        .record(["selecting": .bool(selecting), "archived": .bool(archived), "itemCount": itemCount.map(Value.int) ?? .null])
    }

    static func albumsRecord(collections: [Collection], access: Bool, albumsLimit: Int, hasAddress: Bool, ink: String?) -> Value {
        .record([
            "collections": .list(collections.map(\.record)),
            "access": .bool(access),
            "albumsLimit": .int(albumsLimit),
            "hasAddress": .bool(hasAddress),
            "ink": ink.map(Value.string) ?? .null,
        ])
    }
}

extension StoryMediaInput {
    struct Grid: Equatable {
        var items: [StoryListContextState.Item] = []
        var pinnedIds: [Int32] = []
        var mainPinnedIds: [Int32] = []
        var pinLimit = 3
        var isChannel = false
        var selected: Set<StoryId>?
        var peerReference: PeerReference?
        var standalone = false
        var archive = false
        var isMy = false
        var albums = false
        var album = false
        var transparent = false
        var plain = false
        var loading = false
        var theme: StoryMediaColors?

        func record(_ selectedImageName: String?) -> (LoomRecord, [StoryListContextState.Item], PeerReference?, Set<Int32>) {
            var selected: [String: Value] = [:]
            if let current = self.selected {
                for id in current {
                    selected[StoryTiles.key(id.peerId, id.id)] = .bool(true)
                }
            }
            return ([
                "standalone": .bool(standalone),
                "transparent": .bool(transparent),
                "albums": .bool(albums),
                "isMy": .bool(isMy),
                "archive": .bool(archive),
                "album": .bool(album),
                "isChannel": .bool(isChannel),
                "pinnedIds": .list(mainPinnedIds.map { .int(Int($0)) }),
                "pinLimit": .int(pinLimit),
                "selecting": .bool(self.selected != nil),
                "selected": .record(LoomRecord(selected)),
                "selectedImage": selectedImageName.map(Value.string) ?? .null,
                "loading": .bool(loading),
                "plain": .bool(plain),
                "theme": theme.map { .record(["text": .string($0.text), "grayText": .string($0.grayText), "accent": .string($0.accent), "background": .string($0.background)]) } ?? .null,
            ], items, peerReference, Set(pinnedIds))
        }
    }
}
