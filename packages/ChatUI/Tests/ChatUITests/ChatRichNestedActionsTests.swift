import Foundation
import XCTest
import ChatDrawnRows
import Postbox
import TelegramCore
import InAppSettings
import TelegramTheme
@testable import ChatMessageContent
@testable import InstantPageRendering
@testable import ChatUI

final class ChatRichNestedActionsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func layout(_ blocks: [InstantPageBlock]) -> InstantPageV2Layout {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        return layoutInstantPageV2(webpage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content)), instantPage: page, boundingWidth: 320, horizontalInset: 0, theme: instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings), unsupportedStyle: ChatUnsupportedPapercutStyle.make(presentation: theme, isBubbled: false, tornEdges: false))
    }

    private func table(_ body: InstantPageV2Layout) -> InstantPageV2Layout {
        let frame = CGRect(x: 0, y: 0, width: 320, height: body.contentSize.height + 20)
        return InstantPageV2Layout(contentSize: frame.size, items: [.table(InstantPageV2TableItem(frame: frame, titleSubLayout: nil, titleFrame: nil, contentSize: frame.size, cells: [.init(frame: frame, backgroundColor: nil, subLayout: body)], horizontalLines: [], verticalLines: [], outerFrame: frame, outerCornerRadius: 0, bordered: false, borderColor: .clear))], detailsIndices: [])
    }

    private func host(_ layout: InstantPageV2Layout) throws -> (ArticlePreview, TestWindow) {
        let view = try XCTUnwrap(ArticlePreview())
        view.view.frame = CGRect(x: 0, y: 0, width: 320, height: max(200, layout.contentSize.height))
        let window = UITestBootstrap.window(size: view.view.frame.size, deferred: false)
        window.mount(view.view)
        view.update(layout: layout, theme: instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings))
        return (view, window)
    }

    private func click(_ page: ArticlePreview, point: CGPoint, window: TestWindow) {
        page.view.updateNow()
        #if canImport(AppKit)
        window.click(page.view, at: point)
        #else
        // off the Mac nothing turns a pointer into a press (that is the surface of the window): the press of the button is given as the surface does, down and up at the point
        guard let target = page.view.deepestElement(at: point, where: { !$0.style.disabled && $0.style.onPress != nil }), let press = target.style.onPress else { return XCTFail("nothing to press at \(point)") }
        let origin = page.view.rect(of: target).origin
        for down in [true, false] {
            page.view.runtime.perform(action: press, on: target, arguments: [.bool(down), .double(Double(point.x - origin.x)), .double(Double(point.y - origin.y))])
        }
        #endif
    }

    private func unsupportedPoint(_ layout: InstantPageV2Layout) throws -> CGPoint {
        let item = try XCTUnwrap(layout.items.compactMap { if case let .unsupported(i) = $0 { return i }; return nil }.first)
        let r = item.layout.pillRect(in: item.frame)
        return CGPoint(x: r.midX, y: r.midY)
    }

    private func buttonPoint(_ layout: InstantPageV2Layout) throws -> CGPoint {
        let row = try XCTUnwrap(layout.items.compactMap { if case let .buttonRow(r) = $0 { return r }; return nil }.first)
        let r = try XCTUnwrap(row.buttons.first).frame.offsetBy(dx: row.frame.minX, dy: row.frame.minY)
        return CGPoint(x: r.midX, y: r.midY)
    }

    func testNestedButtonAndUnsupportedCallbacksAndTornBackdrop() throws {
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://telegram.org"), color: nil)
        let innerBtn = layout([.buttonRow(alignment: .left, buttons: [button])])
        let (tblView, tblWin) = try host(table(innerBtn)); defer { tblWin.close() }
        var tapped: [InstantPageButton] = []
        tblView.buttonTapped = { tapped.append($0) }
        try click(tblView, point: buttonPoint(innerBtn), window: tblWin)
        XCTAssertEqual(tapped, [button])

        let detailsBtn = layout([.details(title: .plain("More"), blocks: [.buttonRow(alignment: .left, buttons: [button])], expanded: true)])
        let (dView, dWin) = try host(detailsBtn); defer { dWin.close() }
        dView.buttonTapped = { tapped.append($0) }
        try click(try XCTUnwrap(dView.bodies.values.first), point: buttonPoint(try XCTUnwrap(detailsBtn.items.compactMap { if case let .details(i) = $0 { return i.innerLayout }; return nil }.first)), window: dWin)
        XCTAssertEqual(tapped, [button, button])

        let detailsUnsup = layout([.details(title: .plain("More"), blocks: [.unsupported], expanded: true)])
        let (uView, uWin) = try host(detailsUnsup); defer { uWin.close() }
        let uBody = try XCTUnwrap(uView.bodies.values.first)
        let uInner = try XCTUnwrap(detailsUnsup.items.compactMap { if case let .details(i) = $0 { return i.innerLayout }; return nil }.first)
        var calls = 0
        uView.unsupportedTapped = { calls += 1 }; try click(uBody, point: unsupportedPoint(uInner), window: uWin)
        uView.unsupportedTapped = { calls += 10 }; try click(uBody, point: unsupportedPoint(uInner), window: uWin)
        XCTAssertEqual(calls, 11)

        for wrapped in [false, true] {
            let base = layout([.unsupported])
            let (v, w) = try host(wrapped ? table(base) : base); defer { w.close() }
            var c = 0; v.unsupportedTapped = { c += 1 }
            try click(v, point: unsupportedPoint(base), window: w)
            XCTAssertEqual(c, 1)
        }

        let bubble = CGRect(x: 12, y: 10, width: 300, height: 200)
        let bands = [CGRect(x: 0, y: 40, width: 260, height: 20), CGRect(x: 0, y: 75, width: 260, height: 20)]
        let incoming = try XCTUnwrap(ChatLoomDrawnRichText.tornBackdrop(bands: bands, incoming: true, bubble: bubble, richTop: 20))
        let outgoing = try XCTUnwrap(ChatLoomDrawnRichText.tornBackdrop(bands: bands, incoming: false, bubble: bubble, richTop: 20))
        XCTAssertTrue(incoming.frame == bubble && incoming.custom == "tornBackdrop" && incoming.images.isEmpty && incoming.extra["width"] == outgoing.extra["width"])
        XCTAssertEqual(incoming.extra["solids"], .list([.record(["y": .double(0), "h": .double(40)]), .record(["y": .double(115), "h": .double(85)])]))
        XCTAssertEqual(try XCTUnwrap(incoming.extra["left"]?.asDouble) - (try XCTUnwrap(outgoing.extra["left"]?.asDouble)), 6)
        XCTAssertNil(ChatLoomDrawnRichText.tornBackdrop(bands: [], incoming: true, bubble: bubble, richTop: 20))
    }
}
