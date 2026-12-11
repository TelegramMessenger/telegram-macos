import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class UserInfoPhotoConfirmFlowTests: XCTestCase {
    private final class Flow {
        var calls: [String] = []
        var publish: ((Value) -> Void)?
        var results: [[Value]] = []
    }

    private func runtime(_ flow: Flow, setPhoto: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.photoconfirm.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("peerInfo.photoConfirmation") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("subscribe")
            flow.publish = update
            return {
                flow.calls.append("unsubscribe")
                flow.publish = nil
            }
        }
        libraries.implementAction("ui.done") { args, _ in
            flow.calls.append("done")
            flow.results.append(args)
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("UserInfo.Suggest.Confirm.OK"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["ready"], .string("preview"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.photo_suggestion"))
        let localization = DefaultEnvironment(strings: [
            "UserInfo.Suggest.Confirm": "Suggest this photo for %@?",
            "UserInfo.SetPhoto.Confirm": "Set this photo for %1$@? It replaces any photo %2$@ sets.",
        ])
        let runtime = LoomRuntime(document: document, environment: localization, initialState: ["setPhoto": .bool(setPhoto)], libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func preview(name: String, proposed: String = "contactPhoto:proposed") -> Value {
        .record([
            "firstName": .string(name),
            "lastName": .null,
            "phone": .null,
            "anonymous": .bool(false),
            "current": .string("contactPhoto:current"),
            "proposed": .string(proposed),
        ])
    }

    private func previewRow(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func collect(_ element: Element, inPreview: Bool) {
            let matches = inPreview || element.style.id == "preview"
            if matches { result.append(element) }
            for child in element.children { collect(child, inPreview: matches) }
        }
        collect(runtime.root, inPreview: false)
        return result
    }

    func testSuggestShowsBothPhotosAndConfirmsOnlyOnce() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        let data = preview(name: "Sam")
        XCTAssertTrue(previewRow(runtime).isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["subscribe"])

        try XCTUnwrap(flow.publish)(data)
        let elements = previewRow(runtime)
        XCTAssertEqual(elements.filter { $0.kind == .image }.map { $0.style.image }, [
            "contactPhoto:current", "icon.contactPhotoChevron", "contactPhoto:proposed",
        ])
        XCTAssertEqual(elements.filter { $0.kind == .text }.map { $0.style.text }, ["Suggest this photo for Sam?"])
        XCTAssertTrue(elements.allSatisfy { $0.style.onTap == nil })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.results, [[]])
        XCTAssertEqual(flow.calls, ["subscribe", "done"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
        XCTAssertEqual(runtime.value(of: "preview"), data)
    }

    func testSetShowsItsOwnCopyAndUpdatesTheThumbnail() throws {
        let flow = Flow()
        let runtime = try runtime(flow, setPhoto: true)
        let publish = try XCTUnwrap(flow.publish)
        publish(preview(name: "Maya"))
        XCTAssertEqual(previewRow(runtime).filter { $0.kind == .text }.map { $0.style.text }, ["Set this photo for Maya? It replaces any photo Maya sets."])

        let updated = preview(name: "Maya", proposed: "contactPhoto:updated")
        publish(updated)
        XCTAssertEqual(previewRow(runtime).filter { $0.kind == .image }.last?.style.image, "contactPhoto:updated")
        XCTAssertEqual(runtime.value(of: "preview"), updated)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["subscribe", "done"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
    }

    func testUnavailableContactAndCloseDoNotConfirmAndTheSourceIsDisposed() throws {
        let flow = Flow()
        let runtime = try runtime(flow)
        let publish = try XCTUnwrap(flow.publish)
        publish(preview(name: "Sam"))
        XCTAssertFalse(previewRow(runtime).isEmpty)
        publish(.null)
        XCTAssertTrue(previewRow(runtime).isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertFalse(runtime.handle("close"))
        runtime.stopSources()
        XCTAssertEqual(flow.calls, ["subscribe", "unsubscribe"])
        XCTAssertEqual(flow.results, [])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        XCTAssertEqual(runtime.value(of: "preview"), .null)
    }
}
