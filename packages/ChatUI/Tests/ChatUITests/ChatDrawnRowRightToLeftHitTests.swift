import InlineStickerLayer
import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatDrawnRowRightToLeftHitTests: XCTestCase {
    private static let media = CGRect(x: 12, y: 4, width: 200, height: 120)
    private static let link = CGRect(x: 20, y: 130, width: 120, height: 18)
    private static let button = CGRect(x: 230, y: 150, width: 60, height: 24)

    private func targets() -> String {
        """
        Rect().background("#2266cc").frame(width: \(Int(Self.media.width)), height: \(Int(Self.media.height))).offset(x: \(Int(Self.media.minX)), y: \(Int(Self.media.minY))).id("media")
        Rect().background("#22cc66").frame(width: \(Int(Self.link.width)), height: \(Int(Self.link.height))).offset(x: \(Int(Self.link.minX)), y: \(Int(Self.link.minY))).id("link")
        Rect().background("#cc6622").frame(width: \(Int(Self.button.width)), height: \(Int(Self.button.height))).offset(x: \(Int(Self.button.minX)), y: \(Int(Self.button.minY))).id("button")
        """
    }

    func testRightToLeftCoordinateMappingAndLinkHits() throws {
        for rtl in [false, true] {
            for dx: CGFloat in [0, -36] {
                let mounted = try ChatDrawnRowRightToLeftScene.mount(targets(), rightToLeft: rtl, state: ["dx": .double(Double(dx))])
                let row = try mounted.rect("m1")
                let space = ChatLoomDrawnRowSpace(row: row, dx: dx, rightToLeft: rtl)
                for (id, logical) in [("media", Self.media), ("link", Self.link), ("button", Self.button)] {
                    let drawn = try mounted.rect(id)
                    XCTAssertEqual(space.root(logical).minX, drawn.minX, accuracy: 0.5)
                    XCTAssertEqual(space.root(logical).minY, drawn.minY, accuracy: 0.5)
                    for x in [drawn.minX + 3, drawn.midX, drawn.maxX - 3] {
                        let local = space.local(CGPoint(x: x, y: drawn.midY))
                        XCTAssertTrue(logical.contains(local))
                        XCTAssertEqual(space.root(local).x, x, accuracy: 0.001)
                    }
                }
                if rtl && dx == 0 {
                    let photo = try mounted.rect("media"), click = CGPoint(x: photo.midX, y: photo.midY)
                    XCTAssertTrue(photo.midX > row.midX && !Self.media.contains(ChatLoomDrawnRowSpace(row: row, dx: 0, rightToLeft: false).local(click)))
                }
            }
        }

        let string = NSMutableAttributedString(string: "telegram.org and some more words", attributes: [.font: LoomFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        string.addAttribute(.link, value: "https://telegram.org", range: NSRange(location: 0, length: 12))
        let layout = TelegramTextLayout(string, width: 1000)
        let frame = CGRect(x: Self.link.minX, y: Self.link.minY, width: ceil(layout.layoutSize.width), height: ceil(layout.layoutSize.height))
        let mounted = try ChatDrawnRowRightToLeftScene.mount("Rect().background(\"#22cc66\").frame(width: \(Int(frame.width)), height: \(Int(frame.height))).offset(x: \(Int(frame.minX)), y: \(Int(frame.minY))).id(\"text\")", rightToLeft: true)
        let space = ChatLoomDrawnRowSpace(row: try mounted.rect("m1"), dx: 0, rightToLeft: true), drawn = try mounted.rect("text")
        let first = CGPoint(x: drawn.minX + 8, y: drawn.midY), last = CGPoint(x: drawn.maxX - 8, y: drawn.midY)
        var text = ChatLoomDrawnRowInteraction.HoverText(frame: frame, layout: layout, selectable: true); text.rightToLeft = true
        XCTAssertEqual(try XCTUnwrap(ChatLoomDrawnRowInteraction.link(at: space.local(first), over: [text])).range, NSRange(location: 0, length: 12))
        XCTAssertNil(ChatLoomDrawnRowInteraction.link(at: space.local(last), over: [text]))
        XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: space.local(first), over: [text]), .pointingHand)
        let inner = text.inner(space.local(first))
        XCTAssertEqual(inner.x, 8, accuracy: 0.5)
        let linkRect = try XCTUnwrap(text.link(at: inner)?.3)
        XCTAssertEqual(space.root(text.outer(linkRect)).minX, drawn.minX + linkRect.minX, accuracy: 0.5)
    }
}

final class ChatDrawnRowRightToLeftScene {
    static let rowSize = CGSize(width: 400, height: 200)

    final class Mounted {
        let view: LoomView, window: NSWindow, images: ChatLoomBubbleImages
        init(view: LoomView, window: NSWindow, images: ChatLoomBubbleImages) { self.view = view; self.window = window; self.images = images }
        func rect(_ id: String) throws -> CGRect { view.rect(of: try XCTUnwrap(view.element(id: id), id)) }
        deinit { window.close() }
    }

    static func mount(_ body: String, rightToLeft: Bool, images: ChatLoomBubbleImages = ChatLoomBubbleImages(), state: [String: Value] = [:]) throws -> Mounted {
        let source = """
        meta background = "#ffffff"
        state dx = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { \(body) }
            }.frame(height: \(Int(rowSize.height))).fillWidth().offset(x: dx)
        }.frame(height: \(Int(rowSize.height))).fillWidth().id("m1")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: state, frame: NSRect(origin: .zero, size: rowSize), trust: .app, startsSources: false)
        view.userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        view.structuralAnimation = 0; view.updateNow()
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.orderFrontRegardless()
        view.updateNow(); CATransaction.flush()
        return Mounted(view: view, window: window, images: images)
    }
}

enum ChatDecorationProbe {
    static func view(_ source: String, images: @escaping (String) -> CGImage? = { _ in nil }) throws -> LoomView {
        var theme = LoomTheme.light
        theme.images = images
        theme.colors["background"] = .clear
        let view = LoomView(document: try LoomCompiler.compile("meta background = \"clear\"\n" + source, prelude: LoomPrelude.telegram), theme: theme, frame: CGRect(x: 0, y: 0, width: 100, height: 60), trust: .app)
        view.updateNow()
        return view
    }

    static func pixels(_ view: LoomView, scale: CGFloat) throws -> (bytes: [UInt8], width: Int) {
        let image = try XCTUnwrap(view.snapshotImage(scale: scale)), context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ([UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data), image.width)
    }
}
