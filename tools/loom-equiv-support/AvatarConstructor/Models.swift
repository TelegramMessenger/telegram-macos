import AppKit
import SwiftSignalKit

struct TelegramMediaFile {
    struct Id {
        let namespace: Int32
        let id: Int64
    }

    let fileId: Id
    let stickerText: String?

    init(_ id: Int64, _ stickerText: String? = nil) {
        self.fileId = Id(namespace: 0, id: id)
        self.stickerText = stickerText
    }

    func _parse() -> Self { self }
}

struct ColorPalette {
    let isDark: Bool

    func peerColors(_ index: Int) -> (top: NSColor, bottom: NSColor) {
        let component = CGFloat(index + 1) / 8
        return (.init(deviceRed: component, green: 0.75, blue: 0.5, alpha: 1),
                .init(deviceRed: 0.25, green: component, blue: 0.125, alpha: 1))
    }
}

let dayClassicPalette = ColorPalette(isDark: false)
let nightAccentPalette = ColorPalette(isDark: true)

struct WallpaperSettings {
    let colors: [UInt32]
}

enum TelegramWallpaper {
    struct File {
        let slug: String
        let file: TelegramMediaFile
        let settings: WallpaperSettings
        let isPattern: Bool
    }

    case file(File)
    case builtin
}

enum Wallpaper {
    case file(String, TelegramMediaFile, WallpaperSettings, Bool, Int?)
    case builtin

    init(_ value: TelegramWallpaper) {
        switch value {
        case let .file(file): self = .file(file.slug, file.file, file.settings, file.isPattern, nil)
        case .builtin: self = .builtin
        }
    }

    var settings: WallpaperSettings {
        if case let .file(_, _, settings, _, _) = self { return settings }
        return WallpaperSettings(colors: [])
    }
}

struct StickerPackItem { let file: TelegramMediaFile }
struct SavedStickerItem { let file: TelegramMediaFile }
struct RecentMediaItem { let media: TelegramMediaFile }

enum LoadedStickerPack {
    case loading
    case result(Int, [StickerPackItem], Int)
}

struct FixtureInput {
    var pack: LoadedStickerPack = .result(0, [], 0)
    var saved: [SavedStickerItem?] = []
    var recent: [RecentMediaItem?] = []
    var installed: [StickerPackItem?] = []
    var displayLetters: [String] = []
    var wallpapers: [TelegramWallpaper] = []
    var savedUpdates: [[SavedStickerItem?]] = []
}

struct FixtureStickers {
    struct Contents {
        let value: Any?
        func get<T>(_ type: T.Type) -> T? { value as? T }
    }

    struct OrderedItem { let contents: Contents }
    struct OrderedList { let items: [OrderedItem] }
    struct Entry { let item: Any? }

    let orderedItemListsViews: [OrderedList]
    let entries: [Entry]
}

enum Namespaces {
    enum OrderedItemList {
        static let CloudRecentStickers = 0
        static let CloudSavedStickers = 1
    }

    enum ItemCollection {
        static let CloudStickerPacks = 2
    }
}

typealias PeerId = Int

enum FixtureTarget {
    case avatar
    case peer(PeerId)
}

struct FixtureContext {
    let input: FixtureInput
    var account: Self { self }
    var postbox: Self { self }
    let peerId: PeerId = 1

    init(_ input: FixtureInput) { self.input = input }

    func loadedPeerWithId(_ id: PeerId) -> Signal<FixtureInput, NoError> { .single(input) }

    func itemCollectionsView(orderedItemListCollectionIds: [Int], namespaces: [Int], aroundIndex: Int?, count: Int) -> Signal<FixtureStickers, NoError> {
        func list<T>(_ items: [T?]) -> FixtureStickers.OrderedList {
            .init(items: items.map { .init(contents: .init(value: $0)) })
        }
        return Signal { subscriber in
            for saved in [input.saved] + input.savedUpdates {
                let lists = orderedItemListCollectionIds.map { $0 == Namespaces.OrderedItemList.CloudSavedStickers ? list(saved) : list(input.recent) }
                subscriber.putNext(FixtureStickers(orderedItemListsViews: lists, entries: input.installed.map { .init(item: $0) }))
            }
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }
}
