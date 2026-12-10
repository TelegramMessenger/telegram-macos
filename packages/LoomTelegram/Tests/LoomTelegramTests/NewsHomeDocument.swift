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
        for name in ["selectTab", "reloadFeed", "markAllRead", "setMode", "search", "searchState", "searchResponder"] {
            libraries.implementAction("newsHome.\(name)") { _, _ in }
        }
        libraries.implement("newsHome.pinchMath") { pinchMath($0, reduceMotion: false) }
        libraries.implementSource("newsList.pill") { _, _, update in
            update(pill(unreadAbove: nil))
            return {}
        }
        libraries.implement("newsList.pillAccessibilityLabel") { args in .string(args[0].text) }
        libraries.implementSource("newsList.chrome") { _, _, update in
            update(chrome())
            return {}
        }
        libraries.implementSource("newsList.edge") { _, _, update in
            update(edge())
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

    static func pinchMath(_ args: [Value], reduceMotion: Bool) -> Value {
        guard let ratio = args.first?.asFiniteDouble, ratio > 0 else { return .null }
        let progress = log(ratio) / -log(0.8)
        return ["progress": .double(progress), "tangent": .double(tanh(progress)), "reduceMotion": .bool(reduceMotion)]
    }

    static func pill(unreadAbove: Int?, animated: Bool = false, refreshing: Bool = false) -> Value {
        ["unreadAbove": unreadAbove.map(Value.int) ?? .null, "phase": refreshing ? "pull" : "idle", "animated": .bool(animated)]
    }

    static func chrome(top: Double = 0, bottom: Double = 0, jumpSkeleton: Value = .null, jumpActive: Bool = false, height: Double = 0, cut: Double = 0) -> Value {
        [
            "top": .double(top),
            "bottom": .double(bottom),
            "blur": false,
            "jump": jumpSkeleton.isNull ? .null : ["active": .bool(jumpActive), "height": .double(height), "cut": .double(cut), "skeleton": jumpSkeleton],
            "fades": [],
            "offset": 0,
        ]
    }

    static func edge(distance: Double = 0, previous: Double = 0, canAnimate: Bool = false) -> Value {
        ["distance": .double(distance), "previous": .double(previous), "extent": 20, "canAnimate": .bool(canAnimate)]
    }

    static func refresh(phase: String, gap: Double = 0) -> Value {
        ["phase": .string(phase), "gap": .double(gap), "threshold": 13.5, "at": 0, "bob": false, "wobble": false]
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
