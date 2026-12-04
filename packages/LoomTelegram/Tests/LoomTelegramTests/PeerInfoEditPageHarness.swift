import Foundation
@testable import LoomCompiler
@testable import LoomCore
import LoomUI
import LoomTelegram

enum PeerInfoEditPageHarness {
    private final class Box {
        weak var runtime: LoomRuntime?
        var push: ((Value) -> Void)?
    }

    static func card(_ data: Value, width: Double) -> Value {
        guard case var .record(fields) = data else { return .null }
        fields["key"] = ""
        fields["width"] = .double(width)
        fields["coloured"] = .bool(false)
        fields["cardFill"] = "#00000000"
        return .record(fields)
    }

    static func rows(_ data: Value, width: Double) -> Value {
        .list([.record(["id": 1, "media": "peerinfo-row:1", "height": 2_000, "x": 0, "edit": card(data, width: width)])])
    }

    static func fields(_ data: Value) -> Value {
        guard case let .record(record) = data, let session = record["session"] else { return .null }
        let fields = (record["cards"]?.asList ?? []).flatMap { card -> [Value] in
            guard case let .record(values) = card else { return [] }
            return values["fields"]?.asList ?? []
        }
        return .record(["session": session, "fields": .list(fields)])
    }

    static func document(libraries: LoomLibraries) throws -> Document {
        let packages = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let url = packages.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.page.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                       modules: LoomModules.fileResolver(root: url.deletingLastPathComponent())).encoded())
    }

    static func runtime(_ initial: Value, width: Double, libraries: LoomLibraries, onPush: ((@escaping (Value) -> Void) -> Void)? = nil) throws -> LoomRuntime {
        let box = Box()
        libraries.implementSource("peerEdit.state") { _, _, push in
            box.push = push
            push(fields(initial))
            return { box.push = nil }
        }
        let runtime = LoomRuntime(document: try document(libraries: libraries), initialState: ["rows": rows(initial, width: width)],
                                  libraries: libraries, trust: .app)
        box.runtime = runtime
        onPush? { data in
            box.push?(fields(data))
            box.runtime?.set("rows", rows(data, width: width))
            if let runtime = box.runtime {
                _ = runtime.flush()
                realize(runtime)
            }
        }
        runtime.activateSources()
        _ = runtime.flush()
        realize(runtime)
        return runtime
    }

    static func realize(_ runtime: LoomRuntime) {
        runtime.root.forEachDescendant { list in
            if list.isLazy {
                for index in 0..<list.rowCount { _ = runtime.realize(list, row: index) }
            }
        }
    }

    static func edit(_ runtime: LoomRuntime) -> Value? {
        guard let rows = runtime.value(of: "rows")?.asList, case let .record(row) = rows.first else { return nil }
        return row["edit"]
    }
}
