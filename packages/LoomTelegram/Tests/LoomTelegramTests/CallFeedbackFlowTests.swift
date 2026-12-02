import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class CallFeedbackFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.feedback.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func make(video: Bool, _ calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("calls.rate") { args, _ in calls("rate", args) }
        libraries.implementAction("ui.done") { args, _ in calls("done", args) }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "calls.rate needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "CallFeedback.Title")
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["button"]?.asString, "Modal.Send")
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["headerContentInset"], .int(56))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["width"], .int(300))
        XCTAssertEqual(doc.meta["height"], .int(300))
        XCTAssertEqual(doc.meta["analytics"]?.asString, "call.feedback")
        let call: Value = .record(["id": .int(11), "accessHash": .int(22)])
        let runtime = LoomRuntime(document: doc, initialState: ["call": call, "stars": .int(2), "userInitiated": .bool(true), "video": .bool(video)], libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(find(runtime) { $0.style.id == id }.first, id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    func testVideoReasonsOnlyForVideoCalls() throws {
        let voice = try make(video: false) { _, _ in }
        XCTAssertTrue(find(voice) { $0.style.id == "distorted_video" }.isEmpty)
        XCTAssertEqual(find(voice) { $0.style.id == "echo" }.count, 1)
        let video = try make(video: true) { _, _ in }
        XCTAssertEqual(find(video) { $0.style.id == "pixelated_video" }.count, 1)
    }

    func testSendJoinsCommentAndHashtagsInReasonOrder() throws {
        var calls: [(String, [Value])] = []
        let runtime = try make(video: true) { calls.append(($0, $1)) }
        try tap(runtime, "dropped")
        try tap(runtime, "echo")
        try tap(runtime, "noise")
        try tap(runtime, "noise")
        try tap(runtime, "logs")
        runtime.set("comment", .string("Bad line"))
        XCTAssertTrue(runtime.handle("submit", ["comment"]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.map { $0.0 }, ["rate", "done"])
        XCTAssertEqual(calls[0].1, [.record(["id": .int(11), "accessHash": .int(22)]), .int(2), .string("Bad line\n#echo #dropped"), .bool(true), .bool(false)])

        calls = []
        let plain = try make(video: false) { calls.append(($0, $1)) }
        XCTAssertTrue(plain.handle("primary"))
        XCTAssertEqual(calls[0].1[2], .string(""))
        XCTAssertEqual(calls[0].1[4], .bool(true))
    }

    func testLegacyEntriesOrderL10nKeysAndLimits() throws {
        let voice = try make(video: false) { _, _ in }
        XCTAssertEqual(find(voice) { !$0.style.id.isEmpty }.map(\.style.id), [
            "echo", "noise", "interruptions", "distorted_speech", "silent_local", "silent_remote", "dropped",
            "comment", "logs",
        ])
        XCTAssertEqual(find(voice) { $0.kind == .text }.map(\.style.text), [
            "CallFeedback.WhatWentWrong",
            "CallFeedback.ReasonEcho",
            "CallFeedback.ReasonNoise",
            "CallFeedback.ReasonInterruption",
            "CallFeedback.ReasonDistortedSpeech",
            "CallFeedback.ReasonSilentLocal",
            "CallFeedback.ReasonSilentRemote",
            "CallFeedback.ReasonDropped",
            "CallFeedback.IncludeLogs",
            "CallFeedback.IncludeLogsInfo",
        ])
        XCTAssertEqual(find(voice) { $0.kind == .toggle }.map(\.style.value), [0, 0, 0, 0, 0, 0, 0, 1])
        let comment = try XCTUnwrap(find(voice) { $0.kind == .textField }.first)
        XCTAssertEqual(comment.style.id, "comment")
        XCTAssertEqual(comment.style.placeholder, "CallFeedback.AddComment")
        XCTAssertEqual(comment.style.limit, 0)
        XCTAssertFalse(comment.style.secure)

        let video = try make(video: true) { _, _ in }
        XCTAssertEqual(find(video) { !$0.style.id.isEmpty }.map(\.style.id), [
            "distorted_video", "pixelated_video",
            "echo", "noise", "interruptions", "distorted_speech", "silent_local", "silent_remote", "dropped",
            "comment", "logs",
        ])
        XCTAssertEqual(find(video) { $0.kind == .text }.map(\.style.text), [
            "CallFeedback.WhatWentWrong",
            "CallFeedback.VideoReasonDistorted",
            "CallFeedback.VideoReasonLowQuality",
            "CallFeedback.ReasonEcho",
            "CallFeedback.ReasonNoise",
            "CallFeedback.ReasonInterruption",
            "CallFeedback.ReasonDistortedSpeech",
            "CallFeedback.ReasonSilentLocal",
            "CallFeedback.ReasonSilentRemote",
            "CallFeedback.ReasonDropped",
            "CallFeedback.IncludeLogs",
            "CallFeedback.IncludeLogsInfo",
        ])
        try tap(video, "echo")
        try tap(video, "dropped")
        XCTAssertEqual(find(video) { $0.kind == .toggle }.map(\.style.value), [0, 0, 1, 0, 0, 0, 0, 0, 1, 1])
    }

    func testCommentCounterMatchesLegacyUTF16ThresholdAndOverage() throws {
        let runtime = try make(video: false) { _, _ in }
        func counter(_ length: Int, text: String? = nil) -> Element? {
            runtime.set("comment", .string(text ?? String(repeating: "a", count: length)))
            _ = runtime.flush()
            return find(runtime) { $0.kind == .text && Int($0.style.text) != nil }.first
        }

        XCTAssertNil(counter(169))
        let nearLimit = try XCTUnwrap(counter(170, text: String(repeating: "🙂", count: 85)))
        XCTAssertEqual(nearLimit.style.text, "85")
        XCTAssertEqual(nearLimit.style.foreground, .token("secondary"))
        XCTAssertEqual(counter(254)?.style.text, "1")
        XCTAssertNil(counter(255))
        let overLimit = try XCTUnwrap(counter(256))
        XCTAssertEqual(overLimit.style.text, "-1")
        XCTAssertEqual(overLimit.style.foreground, .token("red"))
    }
}
