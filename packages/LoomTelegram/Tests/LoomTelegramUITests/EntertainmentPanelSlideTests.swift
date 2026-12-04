import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class EntertainmentPanelSlideTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var shown: ((Int) -> Void)?

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        shown = nil
        super.tearDown()
    }

    private final class HostedPage: NSView {
        override var isFlipped: Bool { true }

        override func resizeSubviews(withOldSize oldSize: NSSize) {
            for subview in subviews { subview.frame = bounds }
        }
    }

    private final class PageControl: LoomNativeControl {
        let view: NSView = {
            let page = HostedPage(frame: NSRect(x: 0, y: 0, width: 350, height: 420))
            page.wantsLayer = true
            return page
        }()

        var followsAncestorMotion: Bool { true }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private func panel(initialPage: Int = 0) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.panel.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("entertainmentPanel.state") { _, _, update in
            update(.record(["tabs": .list(["emoji", "stickers", "gifs"].map { .string($0) }), "edge": .bool(true), "backing": .string("#ffffff"), "appearance": .string(""), "dark": .bool(false)]))
            return {}
        }
        libraries.implementSource("entertainmentPanel.shell") { _, _, update in update(.string("glass")); return {} }
        libraries.implementSource("entertainmentPanel.premium") { _, _, _ in {} }
        libraries.implementAction("entertainmentPanel.show") { [weak self] args, _ in
            self?.shown?(["emoji", "stickers", "gifs"].firstIndex(of: args[0].text) ?? 0)
        }
        for name in ["closePremium", "premiumBoarding", "scrollUp", "selected", "paging"] {
            libraries.implementAction("entertainmentPanel.\(name)") { _, _ in }
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var c = LoomUIContext(theme: .light, localize: { $0 })
        c.libraries = libraries
        let media: LoomNativeControlFactory = { element, _ in
            element.style.image.hasPrefix("entertainment.page:") ? PageControl() : nil
        }
        let view = LoomView(document: try Document(data: compiled.encoded()), context: c, initialState: ["page": .int(initialPage), "swipe": .int(initialPage)], frame: NSRect(x: 0, y: 0, width: 350, height: 420), media: media, trust: .app)
        view.hostedViewsFollowScroll = true
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        window.orderFrontRegardless()
        view.updateNow()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return view
    }

    private func slide(_ view: LoomView) -> CASpringAnimation? {
        (view.element(id: "sections")?.renderObject as? ScrollLayer)?.content.animation(forKey: LoomView.revealKey) as? CASpringAnimation
    }

    private func followedPages(_ view: LoomView, _ ids: [String]) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for id in ids {
            let element = try XCTUnwrap(view.element(id: id))
            let control = try XCTUnwrap(view.natives[ObjectIdentifier(element)], id)
            let layer = try XCTUnwrap(control.view.layer)
            let keys = (layer.animationKeys() ?? []).filter { $0.hasPrefix(LoomNativeFollow.keyPrefix) }
            result[id] = keys.compactMap { key in (layer.animation(forKey: key) as? CABasicAnimation).map { "\($0.fromValue ?? 0)>\($0.toValue ?? 0)" } }
        }
        return result
    }

    private func followValues(_ layer: CALayer) -> [[Double]] {
        (layer.animationKeys() ?? []).filter { $0.hasPrefix(LoomNativeFollow.keyPrefix) }.compactMap { key in
            (layer.animation(forKey: key) as? CABasicAnimation).map { animation in
                [animation.fromValue, animation.toValue].map { ($0 as? NSNumber)?.doubleValue ?? .nan }
            }
        }
    }

    func testPickingATabSlidesTheSectionsAndBothHostedPagesFollow() throws {
        let view = try panel()
        XCTAssertNil(slide(view))
        XCTAssertTrue(view.handle("pick", [.int(1)]))
        let animation = try XCTUnwrap(slide(view))
        XCTAssertEqual(animation.fromValue as? CGFloat, 0)
        XCTAssertEqual(animation.toValue as? CGFloat, -350)
        let pages = try followedPages(view, ["page.emoji", "page.stickers"])
        XCTAssertFalse(try XCTUnwrap(pages["page.emoji"]).isEmpty)
        XCTAssertEqual(pages["page.emoji"], pages["page.stickers"])
    }

    func testTheLeavingSectionStaysVisibleAndItsClipStaysOnThePanelWhileItSlidesOut() throws {
        let view = try panel()
        XCTAssertTrue(view.handle("pick", [.int(1)]))
        for (id, leaving) in [("page.emoji", true), ("page.stickers", false)] {
            let element = try XCTUnwrap(view.element(id: id))
            XCTAssertTrue(element.rendered, id)
            let control = try XCTUnwrap(view.natives[ObjectIdentifier(element)], id)
            XCTAssertTrue(control.view.window === view.window, id)
            XCTAssertFalse(control.view.isHiddenOrHasHiddenAncestor, id)
            XCTAssertEqual(control.view.alphaValue, 1)
            let layer = try XCTUnwrap(control.view.layer)
            XCTAssertEqual(layer.frame.minX, leaving ? -350 : 0, id)
            let mask = try XCTUnwrap(layer.mask as? CAShapeLayer, id)
            let clip = try XCTUnwrap(mask.path).boundingBox
            XCTAssertEqual(layer.frame.minX + clip.minX, 0, accuracy: 0.5, "\(id) is clipped to the panel at rest")
            let page = followValues(layer)
            XCTAssertFalse(page.isEmpty, id)
            XCTAssertEqual(followValues(mask), page.map { $0.map { -$0 } }, "\(id) is clipped to the panel while it slides")
            let start = try XCTUnwrap(page.first?.first)
            XCTAssertEqual(layer.frame.minX + CGFloat(start), leaving ? 0 : 350, "\(id) starts from where the other section rests")
        }
    }

    func testAClickOnATabThatTheHostAnswersLaterSlidesTheSections() throws {
        let view = try panel()
        shown = { index in DispatchQueue.main.async { _ = view.handle("pick", [.int(index)]) } }
        let tabs = try XCTUnwrap(view.element(id: "tabs"))
        view.runtime.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(2)])
        view.updateNow()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(try XCTUnwrap(view.element(id: "sections")).selectedPage, 2)
        XCTAssertNotNil(slide(view))
        let pages = try followedPages(view, ["page.emoji", "page.gifs"])
        XCTAssertFalse(try XCTUnwrap(pages["page.emoji"]).isEmpty)
        XCTAssertEqual(pages["page.emoji"], pages["page.gifs"])
    }

    func testRestoringTheLastSectionDoesNotSlide() throws {
        let view = try panel(initialPage: 2)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "sections")).selectedPage, 2)
        XCTAssertNil(slide(view))
        XCTAssertEqual(try followedPages(view, ["page.gifs"]), ["page.gifs": []])
    }
}
