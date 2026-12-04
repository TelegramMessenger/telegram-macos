import Foundation
import LoomCore
import LoomTelegram
@testable import StickerSettingsFixture

private let longTitle = String(repeating: "A very long sticker pack name ", count: 12)
private let rtlTitle = "\u{645}\u{644}\u{635}\u{642}\u{627}\u{62a} 123 \u{645}\u{62a}\u{62d}\u{631}\u{643}\u{629}"
private let preview = StickerPackItem(file: .init(value: .init(fileId: .init(namespace: 0, id: 40), resource: "top item")))
private let thumbnail = Thumbnail(resource: "pack thumbnail", typeHint: .video)

private func info(_ id: Int64, _ title: String, count: Int32 = 8, namespace: Int32 = 0, thumbnail: Thumbnail? = nil) -> StickerPackCollectionInfo {
    .init(id: .init(namespace: namespace, id: id), title: title, shortName: id == 0 ? "" : "pack_\(id)", count: count, thumbnail: thumbnail)
}

private func observeMedia(_ files: LoomStickerFiles, _ observations: ScreenObservations) {
    for (id, file) in files.files.sorted(by: { $0.key < $1.key }) {
        observations.effect("registeredThumbnail", [.string(String(id)), .string(file.resource), .string(file.mimeType)])
    }
}

private func confirmedActions(_ library: LoomLibraries, _ observations: ScreenObservations) {
    library.implementAction("ui.confirm") { args, call in
        observations.finish = { call.send(args[0].text, []) }
    }
}

func featuredStickerExamples() -> [ScreenExample] {
    func example(_ name: String, _ packs: [FeaturedStickerPackItem]?, installed: Set<ItemCollectionId> = []) -> ScreenExample {
        ScreenExample(name: name, makeLibrary: { observations in
            let library = LoomLibraries([LoomTelegramLibraries.featuredStickers])
            library.implementSource("featuredStickers.packs") { _, _, update in
                guard let packs else { return {} }
                update(FeaturedStickerPacksLoomLibrary.record(packs, installed: installed, files: LoomStickerFiles()))
                return {}
            }
            library.implementAction("featuredStickers.open") { _, _ in
                let files = LoomStickerFiles()
                if let packs { _ = FeaturedStickerPacksLoomLibrary.record(packs, installed: installed, files: files) }
                observeMedia(files, observations)
            }
            return library
        })
    }

    func pack(_ info: StickerPackCollectionInfo, _ top: [StickerPackItem] = []) -> FeaturedStickerPackItem {
        .init(info: .init(value: info), topItems: top)
    }

    return [
        example("Waiting for first snapshot", nil),
        example("Empty", []),
        example("One installed pack", [pack(info(42, "One", count: 1, thumbnail: thumbnail), [preview])],
                installed: [.init(id: 42)]),
        example("Server order, missing values, long and right-to-left titles",
                [pack(info(.max, longTitle), [preview]), pack(info(40, rtlTitle, count: 2, namespace: 1, thumbnail: thumbnail)),
                 pack(info(0, "", count: 0)), pack(info(.min, "Unknown count", count: -1))],
                installed: [.init(id: 40), .init(id: .min)]),
    ]
}

func archivedStickerExamples() -> [ScreenExample] {
    func example(_ name: String, _ packs: [ArchivedStickerPackItem]?, installed: Set<ItemCollectionId> = [],
                 removing: Set<ItemCollectionId> = []) -> ScreenExample {
        ScreenExample(name: name, makeLibrary: { observations in
            let library = LoomLibraries([LoomTelegramLibraries.archivedStickers, LoomTelegramLibraries.ui])
            let files = LoomStickerFiles()
            library.implementSource("archivedStickers.packs") { _, _, update in
                update(ArchivedStickerPacksLoomLibrary.record(packs, installed: installed, removing: removing, files: files))
                return {}
            }
            library.implementAction("archivedStickers.open") { _, _ in observeMedia(files, observations) }
            confirmedActions(library, observations)
            return library
        })
    }

    func pack(_ info: StickerPackCollectionInfo, _ top: [StickerPackItem] = []) -> ArchivedStickerPackItem {
        .init(info: info, topItems: top)
    }

    return [
        example("Loading", nil),
        example("Empty archive", []),
        example("One visible pack", [pack(info(3, "One", count: 1, thumbnail: thumbnail))]),
        example("All archived packs are installed again", [pack(info(3, "Hidden"))], installed: [.init(id: 3)]),
        example("Archive order, hidden thumbnail collision, and removal in progress",
                [pack(info(.max, longTitle), [preview]), pack(info(40, "Hidden", thumbnail: thumbnail)),
                 pack(info(4, rtlTitle, count: 0)), pack(info(0, "", count: -1)), pack(info(.min, "Hidden last"))],
                installed: [.init(id: 40), .init(id: .min)], removing: [.init(id: 4), .init(namespace: 1, id: 0)]),
        example("Installed ID in a different namespace", [pack(info(40, "Still archived", namespace: 1), [preview])],
                installed: [.init(id: 40)]),
    ]
}

func customEmojiExamples() -> [ScreenExample] {
    func example(_ name: String, _ entries: [ItemCollectionInfoEntry]?, suggested: Bool = false,
                 events: [String: [Value]] = [:]) -> ScreenExample {
        ScreenExample(name: name, functions: ["customEmoji.suggestion": .bool(suggested)], events: events,
                      identifiesUnnamedTapsByPath: true, makeLibrary: { observations in
            let library = LoomLibraries([LoomTelegramLibraries.customEmoji, LoomTelegramLibraries.ui, LoomTelegramLibraries.stickerPreview])
            let files = LoomStickerFiles()
            library.implementSource("customEmoji.packs") { _, _, update in
                if let entries { publishCustomEmoji(entries, files: files, update: update) }
                return {}
            }
            library.implementAction("customEmoji.openPack") { _, _ in observeMedia(files, observations) }
            confirmedActions(library, observations)
            return library
        })
    }

    func entry(_ info: StickerPackCollectionInfo, count: Int32, first: Any? = nil) -> ItemCollectionInfoEntry {
        .init(info: info, firstItem: first, count: count)
    }

    let unknown = ItemCollectionInfoEntry(info: "Unknown", firstItem: preview, count: 2)
    let zero = entry(info(40, "Empty", thumbnail: thumbnail), count: 0)
    let negative = entry(info(16, "Unknown count"), count: -1)
    let entries = [unknown, entry(info(.max, longTitle), count: 2, first: preview), zero,
                   entry(info(.min, rtlTitle, thumbnail: thumbnail), count: 24), negative,
                   entry(info(0, "", count: 0), count: 1, first: "Unknown")]

    return [
        example("Waiting for first snapshot", nil, events: ["willAppear": []]),
        example("Empty", [], events: ["willAppear": []]),
        example("All entries empty or unknown", [zero, negative, unknown], events: ["willAppear": []]),
        example("One pack", [entry(info(3, "One"), count: 1)], suggested: true,
                events: ["link": ["https://t.me/Stickers"], "toggle": ["suggest"], "willAppear": []]),
        example("Filtered entries, source counts, long and right-to-left titles", entries,
                events: ["reorder": [0, 2], "removeConfirmed": [], "willAppear": []]),
        example("Reorder toward start", entries, events: ["reorder": [2, 0]]),
        example("Reorder outside the visible list", entries, events: ["reorder": [0, 3]]),
        example("Reorder to the same index", entries, events: ["reorder": [1, 1]]),
    ]
}
