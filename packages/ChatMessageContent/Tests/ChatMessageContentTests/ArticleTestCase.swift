#if os(macOS)
import AppKit
#else
import LoomNavigation
#endif
import Colors
import Foundation
import FoundationUtils
import InAppSettings
import InstantPageRendering
import LoomCore
import LoomNavigation
@testable import LoomUI
import PlatformServices
import TelegramCore
import UITestSupport
import XCTest
@testable import ChatMessageContent

class ArticleTestCase: XCTestCase {
    #if os(macOS)
    typealias Window = NSWindow
    #else
    typealias Window = LoomViewWindow
    #endif

    let url = "https://telegram.org"
    let pageTheme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
    private var windows: [Window] = []

    override func setUp() {
        super.setUp()
        #if os(macOS)
        _ = NSApplication.shared
        #endif
        TestTheme.scaledOnce
    }

    override func tearDown() {
        #if os(macOS)
        windows.forEach { $0.close() }
        #endif
        windows = []
        super.tearDown()
    }

    func layout(_ blocks: [InstantPageBlock]) -> InstantPageV2Layout {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return layoutInstantPageV2(webpage: TelegramMediaWebpage(page: page), instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: pageTheme)
    }

    func host(_ layout: InstantPageV2Layout) throws -> (view: ArticlePreview, window: Window) {
        let view = try XCTUnwrap(ArticlePreview())
        view.view.frame = CGRect(origin: .zero, size: layout.contentSize)
        #if os(macOS)
        let window = NSWindow(contentRect: view.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view.view
        #else
        let window = LoomViewWindow(size: layout.contentSize)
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
        return ((view.view as? LoomView)?.tooltips ?? (view.view as? LoomMacPageView)?.tooltips)?.regions ?? []
        #else
        var found: [LoomTooltipRegion] = []
        (view.view as? LoomView)?.runtime.root.forEachDescendant { if !$0.style.tooltip.isEmpty { found.append(LoomTooltipRegion(rect: .zero, text: $0.style.tooltip)) } }
        return found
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
        view.view.window?.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: view.view.window, clickCount: clicks, location: view.view.convert(point, to: nil)))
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
        return (view.view as? LoomView)?.deepestElement(at: point) { !$0.style.disabled && $0.style.onTap != nil }?.style.cursor
        #endif
    }
}
