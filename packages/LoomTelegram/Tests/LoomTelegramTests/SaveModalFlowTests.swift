import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-254):
// - showSaveModal presents a 200x200 notice with a 10 pt rounded translucent black background, clear modal background, no header bar, scale-center appearance, content below background and mouse redirected after closing
// - the notice plays the caller's LocalAnimatedSticker at 200x150 at the top
// - an optional caption (the caller's TextViewLayout) sits at the animation's maxY - 15, up to 160 pt wide; without text only the animation shows
// - caption links run the caller's processURL: the gallery reveals the file in Finder and closes the gallery, AppDelegate and the browser reveal the saved path
// - a link click does not close the notice or finish the signal
// - after the caller's delay the notice closes and the signal completes without a value
// - disposing the signal early closes the notice; closing twice is harmless
// - shouldBlur is accepted but ignored (the blur view branch was unreachable)

final class SaveModalFlowTests: XCTestCase {
    func testSaveConfirmationShowsCallerAnimationAndOptionalCaption() throws {
        let screen = try Screen()
        let notice = try XCTUnwrap(screen.element("notice"))
        XCTAssertEqual(notice.style.width, 200)
        XCTAssertEqual(notice.style.height, 200)
        XCTAssertEqual(notice.style.corners, .record(["all": .int(10), "curve": .string("continuous")]))
        XCTAssertEqual(screen.document.meta["background"], .string("clear"))
        XCTAssertEqual(screen.document.meta["acceptsFocus"], .bool(false))

        let animation = try XCTUnwrap(screen.element("animation"))
        XCTAssertEqual(animation.kind, .media)
        XCTAssertEqual(animation.style.image, "lottie:success_saved")
        XCTAssertEqual(animation.style.width, 200)
        XCTAssertEqual(animation.style.height, 150)
        let caption = try XCTUnwrap(screen.element("caption"))
        XCTAssertEqual(caption.style.spans, .list([
            .record(["text": .string("Photo saved\n")]),
            .record(["text": .string("Show In Finder"), "link": .string("12"), "color": .string("#2481cc")]),
        ]))
        XCTAssertEqual(caption.style.font.weight, "semibold")
        LayoutEngine(measurer: FixedMeasurer()).layout(screen.runtime.root, in: CGSize(width: 200, height: 200))
        XCTAssertEqual(animation.frame, CGRect(x: 0, y: 0, width: 200, height: 150))
        XCTAssertEqual(caption.frame.minY, animation.frame.maxY - 15)
        XCTAssertLessThanOrEqual(caption.frame.width, 160)
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption")])
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(false))

        let animationOnly = try Screen(animation: "other_sticker", caption: [])
        XCTAssertEqual(animationOnly.element("animation")?.style.image, "lottie:other_sticker")
        XCTAssertNil(animationOnly.element("caption"))
        XCTAssertEqual(animationOnly.calls.entries, [Call("saveNotice.caption")])
    }

    func testGalleryFinderLinkForwardsItsIDToTheCallerThatRevealsAndClosesGallery() throws {
        let screen = try Screen()
        try screen.clickLink("12")
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("saveNotice.reveal", [.string("12")])])
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(false))
        XCTAssertNotNil(screen.element("caption"))
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("saveNotice.reveal", [.string("12")]), Call("ui.done")])
    }

    func testAppAndBrowserFinderLinksForwardTheirOwnIDWithoutAnEarlySignalResult() throws {
        for text in ["File saved", "Photo saved", "Video saved"] {
            let spans: [Value] = [
                .record(["text": .string(text + "\n")]),
                .record(["text": .string("Show In Finder"), "link": .string("23"), "color": .string("#2481cc")])
            ]
            let screen = try Screen(caption: [
                .record(["text": .string(text + "\n"), "linkOffset": .null]),
                .record(["text": .string("Show In Finder"), "linkOffset": .int(23)]),
            ])
            XCTAssertEqual(screen.element("caption")?.style.spans, .list(spans))
            try screen.clickLink("23")
            XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("saveNotice.reveal", [.string("23")])])
            XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(false))
        }
    }

    func testLinkOffsetsRemainStringsIncludingZeroAndAfterNonASCIIText() throws {
        let first = "\u{0627}\u{0641}\u{062A}\u{062D} 🖼️"
        let offset = first.utf16.count
        let screen = try Screen(caption: [
            .record(["text": .string(first), "linkOffset": .int(0)]),
            .record(["text": .string("Show In Finder"), "linkOffset": .int(offset)]),
        ])
        XCTAssertEqual(screen.element("caption")?.style.spans, .list([
            .record(["text": .string(first), "link": .string("0"), "color": .string("#2481cc")]),
            .record(["text": .string("Show In Finder"), "link": .string(String(offset)), "color": .string("#2481cc")]),
        ]))
        try screen.clickLink("0")
        try screen.clickLink(String(offset))
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("saveNotice.reveal", [.string("0")]), Call("saveNotice.reveal", [.string(String(offset))])])
    }

    func testTimeoutFinishesTheNoticeWithoutAValueAndDisposalDoesNotFinishItTwice() throws {
        let screen = try Screen()
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(true))
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("ui.done")])
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("ui.done")])
    }

    func testDisposalBeforeTimeoutClosesTheNoticeWithoutRevealingTheFile() throws {
        let screen = try Screen(caption: [])
        XCTAssertTrue(screen.runtime.handle("dismiss"))
        XCTAssertEqual(screen.runtime.value(of: "dismissed"), .bool(true))
        XCTAssertEqual(screen.calls.entries, [Call("saveNotice.caption"), Call("ui.done")])
    }

    private static let linkedCaption: [Value] = [
        .record(["text": .string("Photo saved\n"), "linkOffset": .null]),
        .record(["text": .string("Show In Finder"), "linkOffset": .int(12)]),
    ]

    private struct Call: Equatable {
        let function: String
        let arguments: [Value]

        init(_ function: String, _ arguments: [Value] = []) {
            self.function = function
            self.arguments = arguments
        }
    }

    private final class Calls {
        var entries: [Call] = []
    }

    private final class Screen {
        let document: Document
        let runtime: LoomRuntime
        let calls = Calls()

        init(animation: String = "success_saved", caption: [Value] = SaveModalFlowTests.linkedCaption) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.save.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let calls = self.calls
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("saveNotice.caption") { args, _, update in
                calls.entries.append(Call("saveNotice.caption", args))
                update(.list(caption))
                return {}
            }
            for name in ["saveNotice.reveal", "ui.done"] {
                libraries.implementAction(name) { args, _ in calls.entries.append(Call(name, args)) }
            }
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: ["animation": .string(animation)], libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func clickLink(_ link: String) throws {
            let caption = try XCTUnwrap(element("caption"))
            runtime.perform(action: try XCTUnwrap(caption.style.onLink), on: caption, arguments: [.string(link)])
            _ = runtime.flush()
        }
    }
}
