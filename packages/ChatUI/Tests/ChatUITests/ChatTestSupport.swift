#if !canImport(AppKit)
import LoomNavigation
#endif
import ChatModeTypes
import Foundation
import InputDataUI
import LoomCompiler
import LoomCore
import LoomSignalBridge
import LoomTelegram
@_spi(LoomTools) import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import ChatUI

extension TestWindow {
    func showChanges() {
        #if canImport(AppKit)
        displayIfNeeded()
        #else
        if UITestBootstrap.needsFrame || LoomNavigation.LoomHostMotion.isRunning {
            UITestBootstrap.needsFrame = false
            LoomNavigation.LoomHostMotion.advance(to: LoomNavigation.LoomHostMotion.now())
            root.advanceShownScrolling()
            LoomView.updateWaiting()
        }
        root.layoutSubtreeIfNeeded()
        #endif
    }

    func resize(to size: CGSize) {
        #if canImport(AppKit)
        setContentSize(size)
        #else
        setFrame(CGRect(origin: frame.origin, size: size), display: true)
        #endif
    }

    func mount(_ host: LoomHost) {
        #if canImport(AppKit)
        host.appKitView.map { contentView?.addSubview($0) }
        #else
        (host as? LoomHostView).map(root.addSubview)
        #endif
    }
}

#if !canImport(AppKit)
private extension LoomHostView {
    func advanceShownScrolling() {
        guard !isHidden else { return }
        (self as? LoomView)?.advanceScrolling()
        subviews.forEach { $0.advanceShownScrolling() }
    }
}
#endif

final class AssistantContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind
    let messageLimit: Int? = nil
    var streaming = false
    init(_ kind: ChatCustomContentsKind) { self.kind = kind }
    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> { .never() }
    func isStreaming(_ message: Message) -> Bool { streaming }
    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> { .single([]) }
    func loadMore() {}
}

final class LoomMediaTestContext: MediaModeTestContext, LoomUIContextProviding {
    let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
}

extension ChatHistoryMediaModeTests {
    func registeredQuoteHeight(_ value: Value, block: Int, quoteIsBody: Bool = false) -> Double? {
        guard case let .record(row) = value, let blocks = row["blocks"]?.asList else { return nil }
        let key = "q\(block)"
        for value in blocks {
            guard case let .record(part) = value, case let .record(fold)? = part["f"], fold["k"]?.asString == key else { continue }
            if quoteIsBody { XCTAssertEqual(row["tf"], part["f"]) }
            return fold["h"]?.asDouble
        }
        return nil
    }
}

enum ChatDecorationProbe {
    static func view(_ source: String, images: @escaping (String) -> LoomPixelImage? = { _ in nil }) throws -> LoomView {
        var theme = LoomTheme.light
        theme.images = images
        theme.colors["background"] = .clear
        let view = LoomView(document: try LoomCompiler.compile("meta background = \"clear\"\n" + source, prelude: LoomPrelude.telegram), theme: theme, frame: CGRect(x: 0, y: 0, width: 100, height: 60), trust: .app)
        view.updateNow()
        return view
    }

    static func pixels(_ view: LoomView, scale: CGFloat) throws -> (bytes: [UInt8], width: Int) {
        let image = try XCTUnwrap(view.snapshotImage(scale: scale))
        return (pixels(image), image.width)
    }

    static func pixels(_ image: LoomPixelImage) -> [UInt8] {
        var drawing = LoomPictureDrawing(size: CGSize(width: image.width, height: image.height), space: LoomColorSpace(name: LoomColorSpace.sRGB))
        drawing.draw(image, in: drawing.bounds)
        var bytes: [UInt8] = []
        _ = drawing.image { pixels, width, height, bytesPerRow in
            for row in 0 ..< height {
                for start in stride(from: row * bytesPerRow, to: row * bytesPerRow + width * 4, by: 4) { bytes += [pixels[start + 2], pixels[start + 1], pixels[start], pixels[start + 3]] }
            }
        }
        return bytes
    }
}
