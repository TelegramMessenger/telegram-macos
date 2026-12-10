import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class WebbotShareMessageModalFlowTests: XCTestCase {
    private final class Flow {
        private let document: Document
        private let libraries = LoomTelegramLibraries.registry()
        private(set) lazy var runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        private(set) var calls: [String] = []
        private var publish: ((Value) -> Void)?
        private var reply: ((Bool) -> Void)?

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.sharemessage.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("webbotShareMessage.preview") { [weak self] _, _, update in
                self?.publish = update
                return {}
            }
            libraries.implementAction("webbotShareMessage.pickChats") { [weak self] args, _ in
                guard let self else { return }
                calls.append("pick \(args[0].text)")
                let event = args[0].text
                reply = { [weak self] accepted in
                    guard let self else { return }
                    XCTAssertTrue(runtime.handle(event, [.bool(accepted)]))
                }
            }
            libraries.implementAction("webbotShareMessage.cancel") { [weak self] _, _ in
                self?.calls.append("cancel")
            }
            libraries.implementAction("ui.done") { [weak self] args, _ in
                self?.calls.append("done \(args[0].isTruthy)")
            }
            runtime.activateSources()
            _ = runtime.flush()
        }

        func showPreview() {
            publish?(.record(["user": .record(["firstName": .string("Share Preview Bot"), "anonymous": .bool(false)])]))
            _ = runtime.flush()
        }

        func previewElement() -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == "preview" { result = element }
            }
            return result
        }

        func completePicker(accepted: Bool) {
            reply?(accepted)
            _ = runtime.flush()
        }
    }

    func testPreviewAndAcceptedShare() throws {
        let flow = try Flow()
        XCTAssertNil(flow.previewElement())
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.calls, [])

        flow.showPreview()
        let preview = try XCTUnwrap(flow.previewElement())
        XCTAssertEqual(preview.kind, .media)
        XCTAssertEqual(preview.style.image, "prepared-share:message")
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertEqual(flow.runtime.value(of: "sharing"), .bool(true))
        XCTAssertEqual(flow.calls, ["pick picked"])

        flow.completePicker(accepted: true)
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.calls, ["pick picked", "done true"])
        XCTAssertEqual(flow.runtime.value(of: "result"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "sharing"), .bool(false))
    }

    func testUnacceptedShare() throws {
        let flow = try Flow()
        flow.showPreview()
        XCTAssertTrue(flow.runtime.handle("primary"))
        flow.completePicker(accepted: false)
        XCTAssertEqual(flow.calls, ["pick picked", "done false"])
        XCTAssertEqual(flow.runtime.value(of: "result"), .bool(false))
        XCTAssertEqual(flow.runtime.value(of: "sharing"), .bool(false))
    }

    func testCloseCancelsPickerAndIgnoresLateReply() throws {
        let flow = try Flow()
        flow.showPreview()
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertTrue(flow.runtime.handle("close"))
        flow.completePicker(accepted: true)
        XCTAssertTrue(flow.runtime.handle("primary"))
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.calls, ["pick picked", "cancel", "done false"])
        XCTAssertEqual(flow.runtime.value(of: "result"), .bool(false))
        XCTAssertEqual(flow.runtime.value(of: "sharing"), .bool(false))
    }

    func testCloseWithoutOpeningPicker() throws {
        let flow = try Flow()
        flow.showPreview()
        XCTAssertTrue(flow.runtime.handle("close"))
        XCTAssertEqual(flow.calls, ["cancel", "done false"])
        XCTAssertEqual(flow.runtime.value(of: "result"), .bool(false))
    }
}
