import Foundation
import LoomCore
import LoomTelegram
@testable import PeerInfoUI

enum PeerInfoEditPageRuntime {
    static func make(_ document: Document, record: Value, editing: PeerInfoEditEditing?, environment: LoomEnvironment? = nil, width: CGFloat = 380) -> LoomRuntime {
        var fields: [Value] = []
        var edit: LoomRecord = [:]
        if case let .record(values) = record {
            edit = values
            for card in values["cards"]?.asList ?? [] {
                guard case let .record(cardValues) = card else { continue }
                fields += cardValues["fields"]?.asList ?? []
            }
        }
        edit["key"] = ""
        edit["width"] = .double(Double(width))
        edit["coloured"] = .bool(false)
        edit["cardFill"] = "#00000000"
        let state: Value = .record(["session": edit["session"] ?? .null, "fields": .list(fields)])
        let libraries = LoomLibraries([LoomTelegramLibraries.peerRows, LoomTelegramLibraries.peerEdit])
        libraries.implementSource("peerEdit.state") { _, _, push in
            push(state)
            return {}
        }
        libraries.implementAction("peerEdit.input") { args, _ in
            guard let rawId = args.first?.asString, let id = PeerInfoEditFieldId(rawValue: rawId),
                  let text = args.dropFirst().first?.asString else { return }
            editing?.input(id: id, text: text, entities: args.dropFirst(2).first)
        }
        let rows: Value = .list([.record(["id": 1, "media": "peerinfo-row:1", "height": 2_000, "x": 0, "edit": .record(edit)])])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["rows": rows], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.root.forEachDescendant { list in
            if list.isLazy {
                for index in 0..<list.rowCount { _ = runtime.realize(list, row: index) }
            }
        }
        return runtime
    }

    static func contentHeight(_ runtime: LoomRuntime) -> CGFloat {
        var height: CGFloat = 0
        runtime.root.forEachDescendant { if $0.style.id == "body" { height = $0.frame.height } }
        return height
    }
}
