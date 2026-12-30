import Foundation
import InputDataUI
import InstantPageDocument
import InstantPageRendering
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import XCTest
@testable import InstantPageUI

final class InstantPageStackTests: XCTestCase {
    private final class Log {
        var events: [String] = []
    }

    private final class PageScreen: LoomScreenController {
        var name = ""
        weak var log: Log?

        private func note(_ event: String) { if !name.isEmpty { log?.events.append("\(name).\(event)") } }
        override func viewWillAppear(_ animated: Bool) { note("willAppear"); super.viewWillAppear(animated) }
        override func viewDidAppear(_ animated: Bool) { note("didAppear"); super.viewDidAppear(animated) }
        override func viewWillDisappear(_ animated: Bool) { note("willDisappear"); super.viewWillDisappear(animated) }
        override func viewDidDisappear(_ animated: Bool) { note("didDisappear"); super.viewDidDisappear(animated) }
        override func didRemovedFromStack() { note("removed"); super.didRemovedFromStack() }
    }

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private let log = Log()
    private var window: ReaderTestWindow?

    override func setUp() {
        super.setUp()
        installReaderTheme()
        layOutReaderText()
    }

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func page(_ number: Int64, track: TelegramMediaFile? = nil) throws -> InstantPageStack.Page {
        var blocks: [InstantPageBlock] = [
            .title(.plain("Title \(number)")),
            .details(title: .plain("Outer"), blocks: [.details(title: .plain("Inner"), blocks: [.paragraph(.plain("needle deep"))], expanded: false)], expanded: false),
        ] + (0 ..< 60).map { .paragraph(.anchor(text: .plain("Row \($0) " + String(repeating: "text that wraps when the page is narrow ", count: 6) + ($0 % 20 == 0 ? "needle" : "")), name: "row \($0)")) }
        if let track { blocks.insert(.audio(id: track.fileId, caption: InstantPageCaption(text: .empty, credit: .empty)), at: 52) }
        let content = InstantPage(blocks: blocks, media: track.map { [$0.fileId: .file($0)] } ?? [:], isComplete: true, rtl: false, url: "https://example.com/\(number)", views: nil)
        let id = EngineMedia.Id(namespace: 0, id: number)
        let source = InstantPageSource(page: content, webPage: TelegramMediaWebpage(webpageId: id, content: .Pending(0, nil)))
        let doc = source.document(theme: instantPageThemeForType(.light, settings: .defaultSettings), ring: .black).merging(["ready": true]) { $1 }
        let screen = try PageScreen(.bundled(id: "instantPage.article", bundle: .module), environment: environment)
        screen.name = "c\(number)"
        screen.log = log
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 600, height: 400))
        screen.set("doc", .record(doc))
        screen.loomView?.updateNow()
        return InstantPageStack.Page(webPageId: id, values: ["title": .string("Window \(number)")], controller: screen)
    }

    private func reader(_ root: InstantPageStack.Page, inWindow: Bool = true) throws -> (stack: InstantPageStack, screen: LoomScreenController) {
        let stack = InstantPageStack(root: root)
        let screen = try LoomScreenController(.bundled(id: "instantPage.instantView", bundle: .module), environment: environment, state: ["windowed": false])
        screen.media = stack.media
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.publish") { [weak screen] arguments, _ in arguments.first.map { screen?.onPublish?($0) } }
        screen.libraries = libraries
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 600, height: 400))
        stack.pageSizeProvider = { [weak screen] in screen?.view.bounds.size ?? .zero }
        stack.attach(screen)
        window = makeReaderWindow(screen.view.frame.size)
        if inWindow { window?.contentView?.addSubview(screen.view) }
        stack.viewWillAppear(false)
        stack.viewDidAppear()
        settle(screen, 0.1)
        return (stack, screen)
    }

    private func settle(_ screen: LoomScreenController, _ seconds: TimeInterval = 0.7) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            screen.loomView?.updateNow()
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func topRow(_ page: InstantPageStack.Page) throws -> String {
        let view = try XCTUnwrap(page.controller.loomView)
        view.updateNow()
        var rows: [(y: CGFloat, text: String)] = []
        view.runtime.root.forEachDescendant { element in
            let text = element.kind == .text ? LoomSpans.plainText(element.style.spans) : ""
            let frame = view.absoluteFrame(element)
            if text.hasPrefix("Row "), frame.maxY > 1 { rows.append((frame.minY, text.split(separator: " ")[1].description)) }
        }
        return try XCTUnwrap(rows.min { $0.y < $1.y }).text
    }

    func testReplayingForwardAndBackAtNewWidthsReturnsToTheSameBlock() throws {
        let root = try page(1)
        let (stack, screen) = try reader(root)
        XCTAssertEqual(log.events, ["c1.willAppear", "c1.didAppear"])
        root.controller.handle("toggleDetails", [0, false])
        root.controller.handle("openAnchor", ["row%2030"])
        let row = try topRow(root)
        XCTAssertEqual(row, "29")
        for width: CGFloat in [420, 700, 600] {
            log.events.removeAll()
            stack.push(try page(2))
            settle(screen)
            XCTAssertEqual(stack.stack.count, 2)
            XCTAssertEqual(log.events, ["c1.willDisappear", "c2.willAppear", "c1.didDisappear", "c2.didAppear"])
            weak var left = stack.current?.controller
            screen.view.setFrameSize(CGSize(width: width, height: 400))
            settle(screen, 0.05)
            log.events.removeAll()
            autoreleasepool {
                stack.back()
                settle(screen)
            }
            XCTAssertEqual(log.events, ["c2.removed", "c2.willDisappear", "c1.willAppear", "c2.didDisappear", "c1.didAppear"])
            XCTAssertNil(left)
            XCTAssertEqual(root.controller.view.frame.width, width)
            XCTAssertEqual(try topRow(root), row)
            XCTAssertEqual(root.controller.loomView?.runtime.value(of: "expanded"), .record(["0": true]))
        }
    }

    func testAPageReplacedWhileLoadingOrQueuedIsReleased() throws {
        let (stack, screen) = try reader(try page(1))
        weak var dropped: LoomScreenController?
        try autoreleasepool {
            stack.push(try page(2))
            settle(screen, 0.15)
            let queued = try page(3)
            dropped = queued.controller
            stack.push(queued)
            settle(screen, 0.05)
            stack.push(try page(4))
            settle(screen, 1.4)
        }
        XCTAssertEqual(stack.stack.map(\.webPageId.id), [1, 2, 4])
        XCTAssertNil(dropped)
    }

    func testDidAppearWaitsUntilThePageIsInAWindow() throws {
        let (stack, screen) = try reader(try page(1), inWindow: false)
        XCTAssertEqual(log.events, ["c1.willAppear"])
        window?.contentView?.addSubview(screen.view)
        screen.set("width", 601)
        settle(screen, 0.1)
        XCTAssertEqual(log.events, ["c1.willAppear", "c1.didAppear"])
        XCTAssertEqual(stack.stack.count, 1)
    }

    func testFindCountsShownBlocksKeepsItsMatchAndClosesWithItsPage() throws {
        let root = try page(1)
        let (stack, screen) = try reader(root)
        func found() -> [Value?] { ["findIndex", "found"].map { screen.loomView?.runtime.value(of: $0) }.map { $0?.asRecord?["count"] ?? $0 } }
        var searches = 0
        let onResult = stack.find.onResult
        stack.find.onResult = { searches += $0["status"] == "complete" ? 1 : 0; onResult?($0) }
        screen.handle("openFind")
        screen.set("findQuery", "needle")
        screen.handle("findChanged", ["needle"])
        settle(screen, 0.6)
        XCTAssertEqual(found(), [0, 3])
        screen.handle("findMove", [true])
        XCTAssertGreaterThan(try XCTUnwrap(root.controller.loomView?.firstScroll()).scrollOffset.y, 0)
        root.controller.handle("toggleDetails", [0, false])
        root.controller.handle("toggleDetails", [1, false])
        settle(screen, 0.6)
        XCTAssertEqual(found(), [3, 4])
        XCTAssertLessThan(searches, 4)
        screen.set("findQuery", "absent")
        screen.handle("findChanged", ["absent"])
        settle(screen, 0.6)
        XCTAssertEqual(found(), [.null, 0])
        stack.push(try page(2))
        settle(screen)
        XCTAssertEqual(screen.loomView?.runtime.value(of: "findOpen"), false)
    }

    func testAStepQueuedWhileSearchingReachesAMatchInABlockItBuilds() throws {
        let id = EngineMedia.Id(namespace: 0, id: 9)
        let track = TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: 9), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [.Audio(isVoice: false, duration: 5, title: "needle", performer: "Band", waveform: nil)], alternativeRepresentations: [])
        let (stack, screen) = try reader(try page(1, track: track))
        screen.handle("openFind")
        screen.set("findQuery", "needle")
        screen.handle("findChanged", ["needle"])
        screen.handle("findMove", [true])
        settle(screen)
        XCTAssertEqual(screen.loomView?.runtime.value(of: "findIndex"), 3)
        XCTAssertEqual(screen.loomView?.runtime.value(of: "found")?.asRecord?["count"], 4)
        XCTAssertEqual(stack.stack.count, 1)
    }
}
