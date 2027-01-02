#if os(macOS)
import AppKit
#endif
import Colors
import Foundation
import FoundationUtils
import InAppSettings
import InstantPageRendering
@testable import LoomCore
import LoomNavigation
@testable import LoomUI
import PlatformServices
import TelegramCore
import UITestSupport
import XCTest
@testable import ChatMessageContent

class ArticleTestCase: XCTestCase {
    let url = "https://telegram.org"
    let pageTheme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
    private var windows: [TestWindow] = []

    override func setUp() {
        super.setUp()
        #if os(macOS)
        _ = NSApplication.shared
        #endif
        TestTheme.scaledOnce
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    func layout(_ blocks: [InstantPageBlock]) -> InstantPageV2Layout {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return layoutInstantPageV2(webpage: TelegramMediaWebpage(page: page), instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: pageTheme)
    }

    func host(_ layout: InstantPageV2Layout) throws -> (view: ArticlePreview, window: TestWindow) {
        let view = try XCTUnwrap(ArticlePreview())
        view.view.frame = CGRect(origin: .zero, size: layout.contentSize)
        let window = TestWindow.make(layout.contentSize)
        #if os(macOS)
        window.contentView = view.view
        #else
        window.root.addSubview(view.view)
        #endif
        windows.append(window)
        view.update(layout: layout, theme: pageTheme)
        return (view, window)
    }

    func tooltips(_ view: ArticlePreview) -> [LoomTooltipRegion] {
        view.view.updateNow()
        #if os(macOS)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
        return (view.view as? LoomMacPageView)?.tooltips?.regions ?? []
        #else
        return (view.view as? any LoomPageView).flatMap {
            $0.runtime.request(LoomTooltipRegion.question($0.bounds) + [.null, .double(0)], observing: true).flatMap(LoomTooltipRegion.read)
        } ?? []
        #endif
    }

    func target(_ view: ArticlePreview, at point: CGPoint) -> String? {
        view.view.updateNow()
        return view.view.interactiveRegion(at: point)?.id
    }

    #if os(macOS)
    func mouse(_ type: NSEvent.EventType, _ view: ArticlePreview, at point: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.view.convert(point, to: nil), modifierFlags: flags, timestamp: 0, windowNumber: view.view.window?.windowNumber ?? 0,
                                         context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
    }
    #endif

    func press(_ view: ArticlePreview, at point: CGPoint, clicks: Int = 1) throws {
        view.view.updateNow()
        #if os(macOS)
        view.view.mouseDown(with: try mouse(.leftMouseDown, view, at: point, clicks: clicks))
        #else
        (view.view.window as? TestWindow)?.mouse(.mouseDown, at: view.view.convert(point, to: nil), clicks: clicks)
        (view.view as? LoomView)?.click(at: point)
        #endif
        view.view.updateNow()
    }

    func cursor(_ view: ArticlePreview, at point: CGPoint) throws -> String? {
        #if os(macOS)
        NSCursor.arrow.set()
        view.view.updateNow()
        view.view.mouseMoved(with: try mouse(.mouseMoved, view, at: point, clicks: 0))
        return [NSCursor.iBeam: "iBeam", .pointingHand: "pointingHand", .arrow: "arrow"][NSCursor.current]
        #else
        return (view.view as? LoomView)?.runtime.request([.string("pointer"), .double(Double(point.x)), .double(Double(point.y)), .bool(false)], observing: true).flatMap { (answer: LoomRustReader) -> UInt64? in var reader = answer; return reader.byte() == nil ? nil : reader.integer(4) }.map { [1: "pointingHand", 2: "iBeam"][$0] ?? "arrow" }
        #endif
    }
}
