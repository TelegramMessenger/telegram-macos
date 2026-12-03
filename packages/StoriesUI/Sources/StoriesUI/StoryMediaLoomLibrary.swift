import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

enum StoryMediaLoomLibrary {
    struct Actions {
        let showPanel: (Bool) -> Void
        let pinSelected: () -> Void
        let archiveSelected: () -> Void
        let confirmDeleteSelection: ([Int32], String, String) -> Void
        let addStories: () -> Void
        let openArchive: () -> Void
        let toggleSelection: () -> Void
        var selectAlbum: (Int64) -> Void = { _ in }
        var newAlbum: () -> Void = {}
        var addToAlbum: (Int64) -> Void = { _ in }
        var shareAlbum: (Int64) -> Void = { _ in }
        var renameAlbum: (Int64) -> Void = { _ in }
        var mutationToken: () -> String? = { nil }
        var deleteAlbum: (Int64, String) -> Void = { _, _ in }
        var reorderAlbums: (Int64, Int64) -> Void = { _, _ in }
        var openStory: (String, NSView?) -> Void = { _, _ in }
        var toggleStory: (String) -> Void = { _ in }
        var storyMenu: (String, NSView?) -> Void = { _, _ in }
        var storyAction: (String, String, Int64?) -> Void = { _, _, _ in }
        var loadMore: () -> Void = {}
    }

    enum AlbumChip {
        case all(selected: Bool)
        case album(id: Int64, title: String, selected: Bool)
        case add

        var record: Value {
            switch self {
            case let .all(selected):
                return .record(["id": .int(-1), "kind": .string("all"), "title": .string(""), "selected": .bool(selected)])
            case let .album(id, title, selected):
                return .record(["id": .int(Int(id)), "kind": .string("album"), "title": .string(title), "selected": .bool(selected)])
            case .add:
                return .record(["id": .int(-2), "kind": .string("add"), "title": .string(""), "selected": .bool(false)])
            }
        }
    }

    static func panelRecord(selection: [Int32], archived: Bool, onStage: Bool, access: Bool, album: Bool, hasItems: Bool, ink: NSColor?, tint: NSColor?) -> Value {
        .record([
            "selection": .list(selection.map { .int(Int($0)) }),
            "archived": .bool(archived),
            "onStage": .bool(onStage),
            "access": .bool(access),
            "album": .bool(album),
            "hasItems": .bool(hasItems),
            "ink": .string(ink.map(hex) ?? "text"),
            "tint": tint.map { .string(hex($0)) } ?? .null,
            "addTint": .string(tint.map(hex) ?? "accent"),
        ])
    }

    static func barRecord(selecting: Bool, archived: Bool, hasItems: Bool) -> Value {
        .record(["selecting": .bool(selecting), "archived": .bool(archived), "hasItems": .bool(hasItems)])
    }

    static func albumsRecord(chips: [AlbumChip], access: Bool, shareable: Bool, ink: NSColor?) -> Value {
        let albums = chips.filter { if case .album = $0 { return true } else { return false } }.count
        return .record([
            "chips": .list(chips.map(\.record)),
            "access": .bool(access),
            "reorder": .bool(access && albums > 1),
            "shareable": .bool(shareable),
            "ink": .string(ink.map(hex) ?? "text"),
            "fill": .string(ink.map { hex($0.withAlphaComponent($0.alphaComponent * 0.05)) } ?? "text@0.05"),
        ])
    }

    static func make(panel: Signal<Value, NoError>, bar: Signal<Value, NoError>, albums: Signal<Value, NoError> = .never(), grid: Signal<Value, NoError> = .never(), actions: Actions) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("storyMedia.panel") { _, _, update in
            let disposable = (panel |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("storyMedia.bar") { _, _, update in
            let disposable = (bar |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("storyMedia.albums") { _, _, update in
            let disposable = (albums |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("storyMedia.grid") { _, _, update in
            let disposable = (grid |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("storyMedia.openStory") { args, call in
            guard let id = args.first?.asString else { return }
            actions.openStory(id, call.origin as? NSView)
        }
        libraries.implementAction("storyMedia.toggleStory") { args, _ in
            guard let id = args.first?.asString else { return }
            actions.toggleStory(id)
        }
        libraries.implementAction("storyMedia.storyMenu") { args, call in
            guard let id = args.first?.asString else { return }
            actions.storyMenu(id, call.origin as? NSView)
        }
        libraries.implementAction("storyMedia.storyAction") { args, _ in
            guard args.count > 1 else { return }
            actions.storyAction(args[0].text, args[1].text, args.count > 2 ? args[2].asInt.map(Int64.init) : nil)
        }
        libraries.implementAction("storyMedia.loadMore") { _, _ in
            actions.loadMore()
        }
        libraries.implementAction("storyMedia.selectAlbum") { args, _ in
            guard let id = args.first?.asInt else { return }
            actions.selectAlbum(Int64(id))
        }
        libraries.implementAction("storyMedia.newAlbum") { _, _ in
            actions.newAlbum()
        }
        libraries.implementAction("storyMedia.addToAlbum") { args, _ in
            guard let id = args.first?.asInt else { return }
            actions.addToAlbum(Int64(id))
        }
        libraries.implementAction("storyMedia.shareAlbum") { args, _ in
            guard let id = args.first?.asInt else { return }
            actions.shareAlbum(Int64(id))
        }
        libraries.implementAction("storyMedia.renameAlbum") { args, _ in
            guard let id = args.first?.asInt else { return }
            actions.renameAlbum(Int64(id))
        }
        libraries.implementAction("storyMedia.prepareDelete") { args, call in
            guard args.count > 1, let id = args[1].asInt, let token = actions.mutationToken() else { return }
            call.send(args[0].text, [.int(id), .string(token)])
        }
        libraries.implementAction("storyMedia.deleteAlbum") { args, _ in
            guard args.count > 1, let id = args[0].asInt else { return }
            actions.deleteAlbum(Int64(id), args[1].text)
        }
        libraries.implementAction("storyMedia.reorderAlbums") { args, _ in
            guard args.count > 1, let from = args[0].asInt, let to = args[1].asInt else { return }
            actions.reorderAlbums(Int64(from), Int64(to))
        }
        libraries.implementAction("storyMedia.showPanel") { args, _ in
            actions.showPanel(args.first?.isTruthy ?? false)
        }
        libraries.implementAction("storyMedia.pinSelected") { _, _ in
            actions.pinSelected()
        }
        libraries.implementAction("storyMedia.archiveSelected") { _, _ in
            actions.archiveSelected()
        }
        libraries.implementAction("storyMedia.confirmDeleteSelection") { args, _ in
            guard args.count == 3, let selection = args[0].asList, !selection.isEmpty,
                  let message = args[1].asString, let button = args[2].asString else { return }
            let ids = selection.compactMap { value -> Int32? in
                guard case let .int(id) = value else { return nil }
                return Int32(exactly: id)
            }
            guard ids.count == selection.count else { return }
            actions.confirmDeleteSelection(ids, message, button)
        }
        libraries.implementAction("storyMedia.addStories") { _, _ in
            actions.addStories()
        }
        libraries.implementAction("storyMedia.openArchive") { _, _ in
            actions.openArchive()
        }
        libraries.implementAction("storyMedia.toggleSelection") { _, _ in
            actions.toggleSelection()
        }
        return libraries
    }

    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "text" }
        let r = Int((rgb.redComponent * 255).rounded()), g = Int((rgb.greenComponent * 255).rounded()), b = Int((rgb.blueComponent * 255).rounded()), a = Int((rgb.alphaComponent * 255).rounded())
        return String(format: "#%02x%02x%02x%02x", r, g, b, a)
    }
}
