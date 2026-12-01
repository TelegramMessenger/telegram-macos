import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageUI

final class InstantPageAccessibilityTests: XCTestCase {
    private func makeDocument(_ blocks: [InstantPageBlock]) -> (InstantPageDocumentView, NSWindow) {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        let theme = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        let layout = instantPageLayoutForWebPage(webpage, boundingWidth: 320, safeInset: 0, theme: theme, webEmbedHeights: [:])
        let window = NSWindow(contentRect: NSMakeRect(100, 100, 320, 600), styleMask: [.titled], backing: .buffered, defer: true)
        let scrollView = NSScrollView(frame: NSMakeRect(0, 0, 320, 600))
        let document = InstantPageDocumentView(frame: NSMakeRect(0, 0, 320, max(600, layout.contentSize.height)))
        scrollView.documentView = document
        window.contentView = scrollView
        document.accessibilityTree.items = layout.items
        return (document, window)
    }

    func testArticleExposesHeadingsTextAndLinksInReadingOrder() throws {
        let (document, window) = makeDocument([
            .title(.plain("Guide")),
            .header(.plain("Setup")),
            .subheader(.plain("Details")),
            .paragraph(.concat([.plain("Read "), .url(text: .plain("the docs"), url: "https://example.com", webpageId: nil), .plain(" first")]))
        ])
        var opened: [String] = []
        document.accessibilityTree.openUrl = { opened.append($0.url) }

        let children = try XCTUnwrap(document.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 4)

        XCTAssertEqual(children[0].accessibilityRole()?.rawValue, "AXHeading")
        XCTAssertEqual(children[0].accessibilityLabel(), "Guide")
        XCTAssertEqual(children[0].accessibilityValue() as? NSNumber, 1)
        XCTAssertEqual(children[1].accessibilityLabel(), "Setup")
        XCTAssertEqual(children[1].accessibilityValue() as? NSNumber, 2)
        XCTAssertEqual(children[2].accessibilityLabel(), "Details")
        XCTAssertEqual(children[2].accessibilityValue() as? NSNumber, 3)

        let paragraph = children[3]
        XCTAssertEqual(paragraph.accessibilityRole(), .staticText)
        XCTAssertEqual(paragraph.accessibilityValue() as? String, "Read the docs first")
        XCTAssertTrue(children[0].accessibilityFrame().minY > paragraph.accessibilityFrame().minY)

        let links = try XCTUnwrap(paragraph.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(links.count, 1)
        let link = links[0]
        XCTAssertEqual(link.accessibilityRole(), .link)
        XCTAssertEqual(link.accessibilityLabel(), "the docs")
        let linkFrame = link.accessibilityFrame()
        let paragraphFrame = paragraph.accessibilityFrame()
        XCTAssertGreaterThan(linkFrame.width, 0)
        XCTAssertLessThan(linkFrame.width, paragraphFrame.width)
        XCTAssertGreaterThan(linkFrame.minX, paragraphFrame.minX)
        XCTAssertTrue(paragraphFrame.insetBy(dx: -1, dy: -6).contains(linkFrame))

        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(opened, ["https://example.com"])
        _ = window
    }

    func testDetailsContentIsHiddenWhileCollapsedAndReadableWhenExpanded() throws {
        let (document, window) = makeDocument([
            .paragraph(.plain("Intro")),
            .details(title: .plain("More info"), blocks: [.header(.plain("Inside")), .paragraph(.plain("Hidden body"))], expanded: false)
        ])
        let topLevel = try XCTUnwrap(document.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(topLevel.compactMap { $0.accessibilityValue() as? String }, ["Intro"])

        let details = try XCTUnwrap(document.accessibilityTree.items.compactMap { $0 as? InstantPageDetailsItem }.first)
        let container = NSView(frame: NSMakeRect(0, 0, 320, 200))
        document.addSubview(container)
        let tree = InstantPageAccessibilityTree()
        tree.container = container
        tree.items = details.items
        var expanded = false
        tree.isCollapsed = { !expanded }

        XCTAssertTrue(tree.children(itemViews: []).isEmpty)

        expanded = true
        let inner = try XCTUnwrap(tree.children(itemViews: []) as? [NSAccessibilityElement])
        XCTAssertEqual(inner.count, 2)
        XCTAssertEqual(inner[0].accessibilityRole()?.rawValue, "AXHeading")
        XCTAssertEqual(inner[0].accessibilityLabel(), "Inside")
        XCTAssertEqual(inner[1].accessibilityValue() as? String, "Hidden body")
        _ = window
    }

    func testOffscreenTextScrollsIntoView() throws {
        let blocks: [InstantPageBlock] = (0 ..< 60).map { .paragraph(.plain("Paragraph \($0)")) }
        let (document, window) = makeDocument(blocks)
        let scrollView = try XCTUnwrap(document.enclosingScrollView)
        let children = try XCTUnwrap(document.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.count, 60)
        let last = try XCTUnwrap(children.last)
        XCTAssertEqual(last.accessibilityValue() as? String, "Paragraph 59")
        XCTAssertEqual(scrollView.contentView.bounds.minY, 0)
        last.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollToVisible"))
        XCTAssertGreaterThan(scrollView.contentView.bounds.minY, 0)
        _ = window
    }
}
