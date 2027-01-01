import Foundation
import XCTest
@testable import InputDataUI
import LoomTools
@_spi(LoomDiagnostics) import LoomUI

final class LoomScreenResizeTests: XCTestCase {
    private func screen(_ source: String) throws -> LoomScreenController {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        return try LoomScreenController(.source(source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    func testViewDidResizedUpdatesBothSlotsInOnePass() throws {
        let screen = try screen("meta widthState = \"viewportWidth\"\nmeta heightState = \"viewportHeight\"\nstate viewportWidth = -1\nstate viewportHeight = -1\nText(\"\\(viewportWidth)\")")
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let view = try XCTUnwrap(screen.loomView), slots = { ["viewportWidth", "viewportHeight"].map { view.runtime.value(of: $0) } }
        XCTAssertEqual(slots(), [.int(300), .int(400)])
        var completed: Int { view.hostedPageRevision ?? view.runtime.stats.flushes }
        let passes = completed, size = CGSize(width: 420.75, height: 520.75)
        screen.viewDidResized(size)
        XCTAssertEqual(view.frame.size, size)
        XCTAssertEqual(slots(), [.int(420), .int(520)])
        XCTAssertEqual(view.elements(where: { $0.kind == .text }).map(\.style.text), ["420"])
        XCTAssertEqual(completed, passes + 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(completed, passes + 1)
    }

    func testAMenuGrowsOutOfItsButtonAndGoesBackIntoIt() throws {
        let screen = try screen("Button { Text(\"More\") }.frame(width: 40, height: 30)")
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let view = try XCTUnwrap(screen.loomView), button = CGRect(x: 10, y: 220, width: 40, height: 30)
        func growth(_ seconds: Double?) throws -> (button: LoomKeyframes, panel: LoomKeyframes, content: LoomKeyframes, start: Double, blur: Double) {
            try XCTUnwrap(LoomMenuPresenter.growth(from: button, to: CGSize(width: 180, height: 200), radius: 12, still: false, closingAfter: seconds, asking: view))
        }
        let opening = try growth(nil), closing = try growth(2)
        XCTAssertGreaterThan(opening.panel.duration, 0)
        XCTAssertEqual(Set(opening.button.values.keys), ["x", "y", "scale", "opacity"])
        XCTAssertEqual(opening.panel.values["scaleX"]?.last ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(opening.panel.values["opacity"]?.last ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(closing.panel.values["opacity"]?.last ?? 1, 0, accuracy: 0.01)
        XCTAssertEqual(closing.button.values["opacity"]?.last ?? 0, 1, accuracy: 0.01)
    }

    func testAPageAndItsHeaderChangeTheWindowInOneResize() throws {
        let root = try screen("title \"\"\nScroll { Spacer().frame(width: 340, height: 500) }"), modal = LoomScreenModal(root), window = UITestBootstrap.window(900, 800)
        window.orderFront(nil)
        defer { window.close() }
        LoomScreens.present(modal, for: window, style: .sheet.animated(false))
        for (meta, header) in [("meta pageTransition = \"morph\"\nmeta width = 380\nmeta header = false", 0), ("", 56)] as [(String, CGFloat)] {
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            let page = try screen("title \"\"\n\(meta)\nScroll { Spacer().frame(width: 340, height: 300) }"), box = try XCTUnwrap(modal.modal?.containerView), before = box.frame
            modal.push(page, animated: true)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertEqual(box.bounds.height, 300 + header)
            XCTAssertEqual(page.view.frame.size, box.bounds.size)
            modal.pop(animated: true)
            #if os(macOS)
            let resize = try XCTUnwrap(["bounds", "bounds.size.height"].lazy.compactMap { box.layer?.animation(forKey: $0) as? CABasicAnimation }.first)
            XCTAssertEqual((resize.toValue as? NSValue)?.rectValue.height ?? resize.toValue as? CGFloat, before.height)
            #endif
            XCTAssertEqual(box.frame, before)
            XCTAssertEqual(root.view.frame.size, before.size)
        }
        let sheet = try XCTUnwrap(modal.modal), smallest = LoomDocumentModal.metrics.dimension("smallest")
        sheet.resize(to: .zero, animated: false)
        XCTAssertEqual(sheet.size, CGSize(width: smallest, height: smallest))
    }

    func testASheetGrowsFromThePressedLinkAndAFullOneFollowsItsWindow() throws {
        let linked = LoomScreenModal(try screen("title \"\"\nSpacer().frame(width: 340, height: 100)")), full = LoomScreenModal(try screen("meta fullScreen = true\nSpacer()"))
        let window = UITestBootstrap.window(900, 800), link = CGRect(x: 40, y: 60, width: 90, height: 18), morph = LoomDocumentModal.host.morph
        defer { LoomDocumentModal.host.morph = morph; LoomModals.closeAll(in: window); window.close() }
        var grown: [CGSize] = []
        LoomDocumentModal.host.morph = { grown.append($0.image == nil ? .zero : $0.control.size); return morph($0) }
        LoomModalMorphContext.register(image: UITestBootstrap.pixels(90, 18), screenRect: window.convertToScreen(link))
        LoomScreens.present(linked, for: window)
        wait { !grown.isEmpty }
        XCTAssertEqual(grown, [link.size])
        LoomScreens.present(full, for: window, style: .sheet.animated(false))
        wait { full.view.window != nil }
        for size in [window.frame.size, CGSize(width: 1000, height: 700)] {
            window.contentView?.setFrameSize(size)
            XCTAssertEqual(full.view.frame.size, size)
        }
    }

    func testASheetLaysItsContentOutWhenItsSizeChangesEvenInTheMiddleOfAnUpdate() throws {
        final class Counted: LoomScreenModal {
            var layouts = 0
            override func modalLayout(_ frame: NSRect, curve: LoomCurve?) { layouts += 1; super.modalLayout(frame, curve: curve) }
        }
        let content = Counted(try screen("title \"\"\nSpacer().frame(width: 340, height: 100)")), window = UITestBootstrap.window(900, 800)
        defer { LoomModals.closeAll(in: window); window.close() }
        LoomScreens.present(content, for: window, style: .sheet.animated(false))
        wait { content.view.window != nil }
        let sheet = try XCTUnwrap(content.modal), view = try XCTUnwrap(sheet.view), container = try XCTUnwrap(content.view.superview), opened = content.layouts
        sheet.resize(to: sheet.size, animated: false)
        for active in [true, false] { sheet.setHeaderActive(active, animated: false) }
        XCTAssertEqual(content.layouts, opened)
        sheet.resize(to: CGSize(width: 400, height: 260))
        XCTAssertEqual(content.layouts, opened + 1)
        let inner = LoomView(document: try XCTUnwrap(content.screen.loomView).pageDocument, frame: container.bounds), asked = CGSize(width: 440, height: 300)
        var busy: [Bool] = []
        (inner.autoresizingMask, container.autoresizesSubviews) = ([.width, .height], true)
        container.addSubview(inner)
        inner.updateNow()
        inner.onUpdate = { _ in if busy.isEmpty { busy.append(view.isUpdating); sheet.resize(to: asked, animated: false) } }
        sheet.resize(to: CGSize(width: 420, height: 280), animated: false)
        XCTAssertEqual(busy, [true])
        XCTAssertEqual(content.view.frame.width, asked.width)
        XCTAssertEqual(content.view.frame.size, sheet.containerView?.bounds.size)
    }

    func testDismissingAllLeavesABoxThatAnswersAClickOutsideItself() throws {
        let window = UITestBootstrap.window(900, 800)
        defer { LoomModals.closeAll(in: window); window.close() }
        let written = LoomScreenModal(try screen("title \"\"\non backdropClick() {}\nSpacer().frame(width: 340, height: 100)"))
        let empty = LoomScreenModal(try screen("title \"\"\nSpacer().frame(width: 340, height: 100)"))
        for modal in [written, empty] { XCTAssertTrue(LoomScreens.present(modal, for: window, style: .overlay.animated(false), replacesSameClass: false)) }

        final class Draft: LoomScreenModal {
            var discard: (() -> Void)?
            override func modalBackgroundClick() { discard = takeNavigationAfterDismissal() }
        }
        let draft = Draft(try screen("title \"\"\nSpacer().frame(width: 340, height: 100)"))
        XCTAssertTrue(LoomScreens.present(draft, for: window, style: .overlay.animated(false), replacesSameClass: false))
        var opened = [String]()
        LoomModals.dismissAll(in: window) { opened.append("cancelled") }
        XCTAssertNotNil(draft.discard)
        draft.discard = nil
        LoomModals.dismissAll(in: window) { opened.append("confirmed") }
        XCTAssertTrue(opened.isEmpty)
        draft.closeDirectly()
        try XCTUnwrap(draft.discard)()
        XCTAssertEqual(opened, ["confirmed"])
        XCTAssertEqual(LoomModals.controllers(in: window).map { $0 === written }, [true])
    }
}
