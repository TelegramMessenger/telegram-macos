import Foundation
import LoomCompiler
import LoomCore
import XCTest

struct StoryStageDocument {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/StoriesUI/Loom").standardizedFileURL

    static func source(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
    }

    private let runtime: LoomRuntime

    init() throws {
        let rules = try Self.source("stories.creation.policy.loom"), text = try Self.source("stories.creation.scroll.loom")
        runtime = LoomRuntime(document: try LoomCompiler.compile(text.replacingOccurrences(of: "import \"./stories.creation.policy.loom\"\n", with: rules)), trust: .app)
    }

    func publish(_ event: String, _ value: Value) { XCTAssertTrue(runtime.handle(event, [value]), event) }

    func decide(_ event: String, _ facts: LoomRecord) -> Value {
        publish(event, .record(facts))
        return runtime.value(of: "policyResult") ?? .null
    }
}
