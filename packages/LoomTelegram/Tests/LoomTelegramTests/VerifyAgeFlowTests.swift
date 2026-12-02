import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class VerifyAgeFlowTests: XCTestCase {
    private func document(_ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("VerifyAgeUI/Sources/VerifyAgeUI/Loom/account.verifyage.loom"), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    func testVerifyButtonAndReturnStartTheBotAndDismissOnce() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("ageVerification.openBot") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.append("openBot")
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.append("done")
        }
        let doc = try document(libraries)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["analytics"], .string("app.age_verification"))
        XCTAssertEqual(doc.meta["button"], .string("AgeVerification.Verify"))
        let returnHandler = try XCTUnwrap(doc.meta["returnKey"]?.asString)
        XCTAssertEqual(returnHandler, "primary")

        for handler in ["primary", returnHandler] {
            calls.removeAll()
            let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
            XCTAssertFalse(runtime.handle("close"))
            XCTAssertTrue(calls.isEmpty)
            XCTAssertTrue(runtime.handle(handler))
            XCTAssertTrue(runtime.handle(handler))
            XCTAssertEqual(calls, ["openBot", "done"])
            XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
        }
    }

    func testCountryCopyUsesTheGenericTextWhenTheTranslationIsMissing() throws {
        let libraries = LoomTelegramLibraries.registry()
        let environment = DefaultEnvironment(strings: [
            "AgeVerification.Title": "Age Verification",
            "AgeVerification.Text": "Generic copy",
            "AgeVerification.Text.GB": "UK copy",
        ])
        libraries.implementAction("ageVerification.openBot") { _, _ in XCTFail("The copy cannot open the bot") }
        libraries.implementAction("ui.done") { _, _ in XCTFail("The copy cannot finish the screen") }
        let doc = try document(libraries)

        for (country, expectedCopy) in [("", "Generic copy"), ("GB", "UK copy"), ("XX", "Generic copy")] {
            let runtime = LoomRuntime(document: doc, environment: environment, initialState: ["country": .string(country)], libraries: libraries, trust: .app)
            _ = runtime.flush()
            var body: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == "body" { body = element }
            }
            let content = try XCTUnwrap(body, country)
            XCTAssertNil(content.style.onTap)
            var image: Element?
            var text: Element?
            content.forEachDescendant { element in
                if element.kind == .image { image = element }
                if element.kind == .text { text = element }
            }
            XCTAssertEqual(image?.style.image, "icon.ageVerification")
            XCTAssertEqual(text?.style.text, "Age Verification\n\(expectedCopy)")
            XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        }
    }

    func testLegacyBadgeSizeOrderAndRawL10nKeys() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try document(libraries)
        XCTAssertEqual(doc.meta["button"], .string("AgeVerification.Verify"))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: ["country": .string("")], libraries: libraries, trust: .app)
        _ = runtime.flush()
        var items: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .image || $0.kind == .text { items.append($0) } }
        XCTAssertEqual(items.map(\.kind), [.image, .text])
        XCTAssertEqual(items[0].style.image, "icon.ageVerification")
        XCTAssertEqual(items[0].style.width, 90)
        XCTAssertEqual(items[0].style.height, 90)
        XCTAssertEqual(items[1].style.text, "AgeVerification.Title\nAgeVerification.Text")
        XCTAssertEqual(items[1].style.markdown, "medium")
    }
}
