import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

final class AuthQrMotionTests: XCTestCase {
    func testOpeningLayoutPositionsQrLayersTogetherAndRevealOnlyFades() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.qr.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var publish: ((Value) -> Void)?
        libraries.implementSource("authQr.state") { _, _, update in
            publish = update
            update(.record(["ready": true, "loading": true, "url": "", "loadingCycle": 1, "passkeyAvailable": false]))
            return { publish = nil }
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 380, height: 300), trust: .app)
        view.updateNow()

        let qr = try XCTUnwrap(view.element(id: "qr"))
        let initialFrame = view.rect(of: qr)
        let matrix = try XCTUnwrap(view.element(id: "qr-matrix")?.renderObject as? CALayer)
        let image = try XCTUnwrap(view.element(id: "qr-image")?.renderObject as? CALayer)
        let airplane = try XCTUnwrap(view.element(id: "qr-airplane")?.renderObject as? CALayer)

        view.setFrameSize(NSSize(width: 380, height: 650))
        view.updateNow()

        XCTAssertNotEqual(view.rect(of: qr), initialFrame)
        XCTAssertTrue(matrix.superlayer === qr.renderObject as? CALayer)
        XCTAssertEqual(matrix.position, airplane.position)
        XCTAssertEqual(image.position, airplane.position)

        for layer in [matrix, image, airplane] {
            XCTAssertNil(layer.animation(forKey: "position"))
            XCTAssertNil(layer.animation(forKey: "bounds"))
        }

        try XCTUnwrap(publish)(.record(["ready": true, "loading": false, "url": "tg://login?token=fixture", "loadingCycle": 1, "revealDelay": 3, "passkeyAvailable": false]))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "revealed"), false)
        view.runtime.set("revealed", true)
        view.updateNow()

        XCTAssertEqual(view.runtime.value(of: "revealed"), true)
        XCTAssertTrue(matrix.animation(forKey: "opacity") is CASpringAnimation)
        XCTAssertTrue(image.animation(forKey: "opacity") is CASpringAnimation)
        XCTAssertNil(matrix.animation(forKey: "position"))
        XCTAssertNil(image.animation(forKey: "position"))
    }
}
