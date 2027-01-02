import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatUI

enum ChatDrawnHistoryScene {
    static func row(_ id: Int, height: Int = 40, revision: Int = 1) -> Value { .record(["h": .int(height), "k": .int(id), "r": .int(revision)]) }

    static func open(shareKey: Int? = nil, count: Int = 5) throws -> any LoomPageView {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let document = try Document(data: try LoomScreenBuild.binary(at: directory.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb"), profile: .telegram), limits: .bundled)
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.implement("app.rowData") { args in
            guard args.count == 2, let key = args[0].asInt, let revision = args[1].asInt else { return .null }
            if revision == 3 { return .null }
            var rec: [String: Value] = [
                "list": .bool(true), "boxes": .list([.record(["w": .int(90), "h": .int(revision == 4 ? 86 : 30), "x": .int(45), "y": .int(4), "r": .int(8), "c": .string("accent")])]),
                "text": .list([.record(["text": .string("Message")])]), "tx": .int(60), "ty": .int(8),
                "time": .list([.record(["text": .string("12:00")])]), "dx": .int(120), "dy": .int(revision == 1 ? 16 : 46)
            ]
            if key == shareKey { rec["chrome"] = .record(["share": .record(["n": .string("share"), "w": .int(20), "h": .int(20), "x": .int(150), "y": .int(10)])]) }
            return .record(rec)
        }
        var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries
        var state: [String: Value] = ["rows": .list((1 ... count).map { row($0) })]
        if shareKey == nil { state["ix"] = .record(["4": .record(["ck": .record(["u": .string("check"), "uw": .int(16), "uh": .int(16), "w": .int(16), "h": .int(16), "x": .int(8), "y": .int(10)])])]) }
        let view = LoomPlatformView.openPage(document: document, context: context, initialState: state, frame: NSRect(x: 0, y: 0, width: 300, height: 120), trust: .app, startsSources: false)
        view.structuralAnimation = 0; view.renderMargins = (0, 0); view.updateNow()
        return view
    }
}

final class ChatLoomHistoryRowHoverTests: XCTestCase {
    func testOnlyARowWithAShareButtonHearsThePointer() throws {
        let hoverView = try ChatDrawnHistoryScene.open(shareKey: 2, count: 2)
        func hoverTarget(_ id: String) throws -> Element {
            let hits = hoverView.elements(where: { $0.style.onHover != nil && sequence(first: $0, next: \.parent).contains { $0.style.id == id } }, limit: 1)
            return try XCTUnwrap(hits.first)
        }
        let noShare = try hoverTarget("m1"), share = try hoverTarget("m2")
        hoverView.runtime.perform(action: try XCTUnwrap(noShare.style.onHover), on: noShare, arguments: [.bool(true)])
        XCTAssertTrue(hoverView.runtime.value(of: "chromeHover") == .int(-1) && !hoverView.runtime.hasPendingChanges && !hoverView.hasPendingUpdate)
        hoverView.runtime.perform(action: try XCTUnwrap(share.style.onHover), on: share, arguments: [.bool(true)])
        XCTAssertTrue(hoverView.runtime.value(of: "chromeHover") == .int(2) && hoverView.runtime.hasPendingChanges && hoverView.hasPendingUpdate)
        hoverView.runtime.perform(action: try XCTUnwrap(share.style.onHover), on: share, arguments: [.bool(false)])
        XCTAssertEqual(hoverView.runtime.value(of: "chromeHover"), .int(-1))
    }
}
