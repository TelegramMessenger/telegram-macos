#if os(macOS)
import AppKit
#else
import LoomNavigation
#endif
import ColorPalette
import Colors
import Foundation
import FoundationUtils
import InAppSettings
import InstantPageRendering
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import ThemeSettings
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
        System.updateScaleFactor(2)
        System.liquidGlass = false
        TelegramThemeHooks.install(.init(
            image: { _ in LoomImage(size: CGSize(width: 16, height: 16)) }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }
        ))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
        InstantPageRenderHooks.install(.init(renderMath: { _, _, _, _, _ in nil }))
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
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: pageTheme)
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

    func target(_ view: ArticlePreview, at point: CGPoint) -> Element? {
        view.view.deepestElement(at: point) { !$0.style.disabled && $0.style.onTap != nil }
    }
}
