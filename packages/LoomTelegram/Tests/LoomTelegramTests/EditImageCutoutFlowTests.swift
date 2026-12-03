import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditImageCutoutFlowTests: XCTestCase {
    private static let legacyBehaviors = [
        "Open the editor, warm up recognition, show the original photo and hint, and notify the caller.",
        "Lift only when clicking inside the fitted photo, show processing and ignore duplicate clicks.",
        "No subject or preview is recoverable: stop the spinner, show the notice and allow retry.",
        "A successful lift shows the subject, checkerboard, Undo and Add Outline. Remove Outline restores the original preview.",
        "Undo (the button or Cmd+Z, which imageCutout.appear binds to the undo event while the editor is open) restores the photo and hint, releases the current subject and preserves the user's outline choice for the next lift. Undo without a subject beeps.",
        "Done and Return require a subject in the avatar flow. The sticker flow also accepts an uncut photo.",
        "Done accepts only one export at a time, forwards the selected outline mode and blocks editing and cancellation during export.",
        "Whole-image export supersedes recognition in progress and ignores its stale reply.",
        "Export failure tells the caller, beeps, leaves the editor open and allows another attempt.",
        "Direct export reports the edited mode and returns the temporary URL and dimensions before closing.",
        "Destination-menu export reports the edited mode, opens at Done and stays open until the caller's chosen destination requests closure.",
        "Cancel and modal close stop pending recognition, notify the caller and finish without a file. Late results cannot reopen the editor.",
    ]

    private static let subject: Value = .record([
        "x": .double(0.25), "y": .double(0.2), "w": .double(0.5), "h": .double(0.6),
        "plain": .record(["image": .string("cutout:plain:fixture"), "width": .int(420), "height": .int(512)]),
        "outlined": .record(["image": .string("cutout:outlined:fixture"), "width": .int(430), "height": .int(512)]),
        "time": .double(1),
    ])
    private static let output: Value = .record([
        "url": .string("file:///tmp/export.webp"), "width": .int(430), "height": .int(512),
    ])

    private static func source() throws -> String {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        return try String(contentsOf: packages.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/imagecanvas.cutout.loom"), encoding: .utf8)
    }

    private struct Invocation: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Harness {
        let runtime: LoomRuntime
        let document: Document
        var calls: [Invocation] = []

        init(whole: Bool = false, menu: Bool = false) throws {
            let libraries = LoomTelegramLibraries.registry()
            var record: ((Invocation) -> Void)?
            for name in LoomTelegramLibraries.imageCutout.functions.map(\.name) + ["ui.toast", "ui.beep", "ui.done"] {
                libraries.implementAction(name) { args, _ in record?(Invocation(name, args)) }
            }
            document = try LoomCompiler.compile(EditImageCutoutFlowTests.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: document, initialState: ["allowsWholeImage": .bool(whole), "hasOutputMenu": .bool(menu)], libraries: libraries, trust: .app)
            record = { [weak self] in self?.calls.append($0) }
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ root: Element) -> Element? {
                if root.style.id == id { return root }
                return root.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let element = element(id), let action = element.style.onTap else {
                return XCTFail("No tap target: \(id)", file: file, line: line)
            }
            if !element.style.disabled { runtime.perform(action: action, on: element) }
            _ = runtime.flush()
        }

        func send(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args), "Missing handler: \(name)")
            _ = runtime.flush()
        }

        func state(_ name: String) -> Value? { runtime.value(of: name) }

        func frame(_ id: String) -> CGRect? {
            guard let element = element(id) else { return nil }
            var frame = element.frame
            var parent = element.parent
            while let current = parent {
                if !current.kind.isTransparent {
                    frame.origin.x += current.frame.minX
                    frame.origin.y += current.frame.minY
                }
                parent = current.parent
            }
            return frame
        }

        func liftSubject() {
            tap("photo")
            send("lifted", [.string("ready"), EditImageCutoutFlowTests.subject])
        }
    }

    func testOpenAndValidateDone() throws {
        XCTAssertEqual(Self.legacyBehaviors.count, 12)
        let editor = try Harness()
        editor.send("appear")
        XCTAssertNotNil(editor.element("hint"))
        XCTAssertNotNil(editor.element("photo"))
        XCTAssertNil(editor.element("processing"))
        XCTAssertNil(editor.element("outline"))
        XCTAssertNil(editor.element("undo"))
        XCTAssertEqual(editor.element("done")?.style.disabled, true)
        editor.tap("done")
        XCTAssertEqual(editor.document.meta["returnKey"], .string("done"))
        editor.send("done")
        editor.send("undo")
        XCTAssertEqual(editor.calls, [.init("imageCutout.appear"), .init("ui.beep")])
        XCTAssertEqual(editor.state("subject"), .null)
        XCTAssertEqual(editor.state("closing"), .bool(false))
    }

    func testRecognitionLimitsAndFailure() throws {
        let editor = try Harness()
        editor.tap("photo")
        XCTAssertNotNil(editor.element("processing"))
        XCTAssertEqual(editor.state("processing"), .bool(true))
        editor.tap("photo")
        XCTAssertEqual(editor.calls, [.init("imageCutout.lift", [.string("photo"), .string("lifted")])])
        editor.send("lifted", [.string("ignored"), .null])
        XCTAssertNil(editor.element("processing"))
        editor.tap("photo")
        editor.send("lifted", [.string("missing"), .null])
        XCTAssertEqual(editor.calls.last, .init("ui.toast", [.string("Gallery.Subject.NotFound")]))
        XCTAssertNil(editor.element("processing"))
        XCTAssertNotNil(editor.element("hint"))
        editor.tap("photo")
        XCTAssertNotNil(editor.element("processing"))
    }

    func testCutoutOutlineAndUndo() throws {
        let editor = try Harness()
        editor.liftSubject()
        XCTAssertEqual(editor.state("subject"), Self.subject)
        XCTAssertNil(editor.element("photo"))
        XCTAssertNil(editor.element("hint"))
        XCTAssertNil(editor.element("processing"))
        XCTAssertNotNil(editor.element("subject"))
        XCTAssertNotNil(editor.element("undo"))
        XCTAssertNotNil(editor.element("outline"))
        XCTAssertEqual(editor.element("checkerboard")?.style.opacity, 1)
        XCTAssertEqual(editor.element("done")?.style.disabled, false)
        editor.send("photo")
        XCTAssertEqual(editor.calls.count, 1)
        editor.tap("outline")
        XCTAssertEqual(editor.state("outlined"), .bool(true))
        editor.tap("outline")
        XCTAssertEqual(editor.state("outlined"), .bool(false))
        editor.tap("outline")
        editor.tap("undo")
        XCTAssertEqual(editor.calls.last, .init("imageCutout.discardSubject"))
        XCTAssertNil(editor.element("subject"))
        XCTAssertNil(editor.element("undo"))
        XCTAssertNil(editor.element("outline"))
        XCTAssertEqual(editor.element("checkerboard")?.style.opacity, 0)
        XCTAssertEqual(editor.element("done")?.style.disabled, true)
        XCTAssertNotNil(editor.element("hint"))
        editor.liftSubject()
        XCTAssertEqual(editor.state("outlined"), .bool(true))
        XCTAssertEqual(editor.state("outlineChanges"), .int(0))
        editor.send("undo")
        XCTAssertEqual(editor.calls.last, .init("imageCutout.discardSubject"))
        XCTAssertNil(editor.element("subject"))
        editor.send("undo")
        XCTAssertEqual(editor.calls.last, .init("ui.beep"))
    }

    func testCutoutExportLocksEditingAndRetries() throws {
        let editor = try Harness()
        editor.liftSubject()
        editor.tap("outline")
        editor.tap("done")
        XCTAssertEqual(editor.state("exporting"), .bool(true))
        let prepare = Invocation("imageCutout.prepare", [.bool(true), .bool(true), .string("prepared")])
        XCTAssertEqual(editor.calls.last, prepare)
        editor.tap("done")
        editor.tap("outline")
        editor.tap("cancel")
        editor.send("close")
        XCTAssertEqual(editor.calls.suffix(1), [prepare])
        XCTAssertEqual(editor.state("outlined"), .bool(true))
        editor.tap("undo")
        XCTAssertEqual(editor.calls.last, .init("ui.beep"))
        XCTAssertEqual(editor.state("subject"), Self.subject)
        editor.send("prepared", [.null])
        XCTAssertEqual(Array(editor.calls.suffix(2)), [.init("imageCutout.preparationFailed"), .init("ui.beep")])
        XCTAssertEqual(editor.state("exporting"), .bool(false))
        XCTAssertEqual(editor.state("closing"), .bool(false))
        editor.tap("outline")
        editor.send("done")
        XCTAssertEqual(editor.calls.last, .init("imageCutout.prepare", [.bool(true), .bool(false), .string("prepared")]))
        editor.send("prepared", [Self.output])
        XCTAssertEqual(Array(editor.calls.suffix(2)), [.init("imageCutout.outputPrepared", [.bool(true)]), .init("ui.done", [Self.output])])
        XCTAssertEqual(editor.state("closing"), .bool(true))
    }

    func testWholeImageExportSupersedesLiftAndCanRetry() throws {
        let editor = try Harness(whole: true)
        XCTAssertEqual(editor.element("done")?.style.disabled, false)
        editor.tap("photo")
        editor.send("done")
        let prepare = Invocation("imageCutout.prepare", [.bool(false), .bool(false), .string("prepared")])
        XCTAssertEqual(editor.calls.last, prepare)
        XCTAssertNil(editor.element("processing"))
        editor.send("lifted", [.string("ready"), Self.subject])
        XCTAssertNil(editor.element("subject"))
        editor.send("prepared", [.null])
        editor.tap("photo")
        XCTAssertNotNil(editor.element("processing"))
        editor.tap("done")
        XCTAssertEqual(editor.calls.last, prepare)
        editor.send("prepared", [Self.output])
        XCTAssertEqual(Array(editor.calls.suffix(2)), [.init("imageCutout.outputPrepared", [.bool(false)]), .init("ui.done", [Self.output])])
        XCTAssertEqual(editor.state("closing"), .bool(true))
    }

    func testDestinationRouting() throws {
        let editor = try Harness(whole: true, menu: true)
        editor.liftSubject()
        editor.tap("done")
        editor.send("prepared", [Self.output])
        XCTAssertEqual(Array(editor.calls.suffix(2)), [
            .init("imageCutout.outputPrepared", [.bool(true)]),
            .init("imageCutout.showOutputMenu", [.string("done"), Self.output, .string("destinationFinished")]),
        ])
        XCTAssertEqual(editor.state("closing"), .bool(false))
        XCTAssertEqual(editor.state("exporting"), .bool(false))
        editor.send("destinationFinished")
        XCTAssertEqual(editor.calls.last, .init("ui.done", [.null]))
        XCTAssertEqual(editor.state("closing"), .bool(true))
        let callCount = editor.calls.count
        editor.send("destinationFinished")
        editor.send("close")
        XCTAssertEqual(editor.calls.count, callCount)
    }

    func testCancelAndCloseIgnoreLateResults() throws {
        for cancelButton in [true, false] {
            let editor = try Harness()
            editor.tap("photo")
            if cancelButton { editor.tap("cancel") } else { editor.send("close") }
            XCTAssertEqual(Array(editor.calls.suffix(2)), [.init("imageCutout.cancel"), .init("ui.done", [.null])])
            XCTAssertEqual(editor.state("closing"), .bool(true))
            XCTAssertEqual(editor.state("processing"), .bool(false))
            let callCount = editor.calls.count
            editor.send("lifted", [.string("missing"), .null])
            editor.send("prepared", [Self.output])
            editor.send("done")
            editor.send("close")
            XCTAssertEqual(editor.calls.count, callCount)
            XCTAssertEqual(editor.state("subject"), .null)
        }
    }

    func testAppTrustRequired() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(Self.source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testLegacyPhotoAndControlPositions() throws {
        let editor = try Harness()
        let layout = LayoutEngine(measurer: FixedMeasurer())
        let size = CGSize(width: 720, height: 560)
        layout.layout(editor.runtime.root, in: size)
        XCTAssertEqual(editor.frame("photo"), CGRect(x: 98, y: 84, width: 523, height: 392))
        XCTAssertEqual(editor.frame("checkerboard"), CGRect(x: 164, y: 84, width: 392, height: 392))
        XCTAssertEqual(editor.frame("cancel"), CGRect(x: 140, y: 504, width: 40, height: 40))
        XCTAssertEqual(editor.frame("done"), CGRect(x: 540, y: 504, width: 40, height: 40))
        editor.liftSubject()
        layout.layout(editor.runtime.root, in: size)
        XCTAssertEqual(editor.frame("undo"), CGRect(x: 16, y: 16, width: 40, height: 40))
        XCTAssertEqual(editor.frame("subject"), CGRect(x: 225, y: 115, width: 270, height: 330))
    }
}
