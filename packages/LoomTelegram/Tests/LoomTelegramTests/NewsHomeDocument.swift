import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

enum NewsHomeDocument {
    static func registerDefaults(_ libraries: LoomLibraries) {
        libraries.implementSource("newsHome.state") { _, _, update in
            update(.record(["mode": .int(0)]))
            return {}
        }
        for name in ["selectTab", "reloadFeed", "markAllRead", "setMode", "search", "searchState", "searchResponder", "pinchBegin", "pinchStep"] {
            libraries.implementAction("newsHome.\(name)") { _, _ in }
        }
        libraries.implement("newsHome.pinchScale") { args in .double(args[0].asDouble ?? 1) }
        libraries.implementSource("newsList.pill") { _, _, update in
            update(pill(title: nil))
            return {}
        }
        libraries.implementSource("newsList.chrome") { _, _, update in
            update(chrome())
            return {}
        }
        libraries.implementSource("newsList.edge") { _, _, update in
            update(.record(["visible": .double(0), "animated": .bool(false)]))
            return {}
        }
        libraries.implementSource("newsList.refresh") { _, _, update in
            update(refresh(phase: "idle"))
            return {}
        }
        libraries.implementSource("newsList.rows") { _, _, update in
            update(.list([]))
            return {}
        }
        libraries.implementSource("newsList.avatars") { _, _, update in
            update(.list([]))
            return {}
        }
        libraries.implementAction("newsList.openNewPosts") { _, _ in }
        for name in ["rowAction", "feedback", "open", "menuPick", "openTile", "openPeer", "swipe", "interest"] {
            libraries.implementAction("newsList.\(name)") { _, _ in }
        }
        libraries.implement("newsList.menu") { _ in .list([]) }
        libraries.implementSource("newsSearch.rows") { _, _, update in
            update(.list([]))
            return {}
        }
        libraries.implementSource("newsSearch.avatars") { _, _, update in
            update(.list([]))
            return {}
        }
        libraries.implementSource("newsSearch.results") { _, _, _ in {} }
        for name in ["present", "layout", "track"] {
            libraries.implementAction("newsSearch.\(name)") { _, _ in }
        }
        libraries.implementAction("ui.focus") { _, _ in }
        libraries.implementAction("ui.unfocus") { _, _ in }
        libraries.implementAction("ui.menu") { _, _ in }
    }

    static func pill(title: String?, animated: Bool = false, refreshing: Bool = false) -> Value {
        .record(["title": title.map(Value.string) ?? .null, "label": .string(title ?? ""), "refreshing": .bool(refreshing), "animated": .bool(animated)])
    }

    static func chrome(top: Double = 0, bottom: Double = 0, jumpSkeleton: Value = .null, jumpActive: Bool = false, distance: Double = 0, fades: [Value] = []) -> Value {
        .record([
            "top": .double(top),
            "bottom": .double(bottom),
            "blur": .bool(false),
            "jump": .record(["active": .bool(jumpActive), "animated": .bool(false), "distance": .double(distance), "skeleton": jumpSkeleton]),
            "fades": .list(fades),
        ])
    }

    static func refresh(phase: String) -> Value {
        .record(["phase": .string(phase), "progress": .double(0), "ring": .double(0), "scale": .double(1), "opacity": .double(1), "at": .double(0), "bob": .bool(false), "wobble": .bool(false)])
    }

    static func loomRoot(file: StaticString = #filePath) -> URL {
        var root = URL(fileURLWithPath: "\(file)")
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("NewsUI/Sources/NewsUI/Loom")
    }

    static func document(libraries: LoomLibraries, file: StaticString = #filePath) throws -> Document {
        let directory = loomRoot(file: file)
        let source = try String(contentsOf: directory.appendingPathComponent("news.home.loom"), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        return try Document(data: document.encoded())
    }

    static func runtime(libraries: LoomLibraries, file: StaticString = #filePath) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try document(libraries: libraries, file: file), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }
}
