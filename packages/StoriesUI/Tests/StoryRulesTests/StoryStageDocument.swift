import Foundation
import LoomCompiler
import LoomCore
import XCTest

struct StoryStageDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/StoriesUI/Loom").standardizedFileURL

    static func source(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
    }

    private let runtime: LoomRustSession

    init() throws {
        let rules = try Self.source("stories.creation.policy.loom"), text = try Self.source("stories.creation.scroll.loom")
        let source = text.replacingOccurrences(of: "import \"./stories.creation.policy.loom\"\n", with: rules)
        runtime = LoomRustSession(document: try LoomCompiler.compile(source, trust: .app, modules: { path, _ in
            let name = path.replacingOccurrences(of: "telegram:", with: "")
            return LoomModuleSource(id: path, text: try Self.source("../../../../LoomTelegram/Sources/LoomTelegram/Resources/modules/\(name).loom"))
        }), trust: .app)
    }

    func publish(_ event: String, _ value: Value) { XCTAssertTrue(runtime.handle(event, [value]), event) }

    func decide(_ event: String, _ facts: LoomRecord) -> Value {
        publish(event, .record(facts))
        return runtime.value(of: "policyResult") ?? .null
    }
}
