import ChatModeTypes
import Foundation
import InputDataUI
import LoomCompiler
import LoomApp; import LoomCore
import LoomNavigation
import LoomTelegram
@_spi(LoomTools) import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import XCTest
@testable import ChatUI

class ChatUITestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }
}

class ChatEnglishUITestCase: ChatUITestCase {
    override func setUp() {
        super.setUp()
        applyMacEnglishStrings()
    }
}

class ChatHistoryHooksTestCase: ChatUITestCase {
    override func setUp() {
        super.setUp()
        installChatHistoryTestHooks()
    }
}

class ChatPurgedImagesTestCase: ChatUITestCase {
    override func setUp() {
        super.setUp()
        purgeImageCachesForMemoryPressure()
    }
}

extension TestWindow {
    func showChanges() {
        #if canImport(AppKit)
        displayIfNeeded()
        #else
        LoomHostMotion.advance(to: LoomHostMotion.now())
        advanceScrolling(in: root)
        root.layoutSubtreeIfNeeded()
        #endif
    }

    #if !canImport(AppKit)
    private func advanceScrolling(in host: LoomHostView) {
        (host as? any LoomPageView)?.advanceScrolling()
        host.subviews.forEach(advanceScrolling)
    }
    #endif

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

final class AssistantContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind
    let messageLimit: Int? = nil
    var streaming = false
    var hasStagedFiles = false
    private(set) var enqueued: [EnqueueMessage] = []
    var tokenize: ((String) -> String?)?
    func pasteToken(for text: String) -> String? { tokenize?(text) }
    init(_ kind: ChatCustomContentsKind) { self.kind = kind }
    var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> { .never() }
    func isStreaming(_ message: EngineRawMessage) -> Bool { streaming }
    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> { enqueued = messages; return .single([]) }
    private(set) var deleted: [EngineMessage.Id] = []
    func deleteMessages(ids: [EngineMessage.Id]) { deleted += ids }
    func messagesAtIds(_ ids: [EngineMessage.Id], album: Bool) -> Signal<[EngineRawMessage], NoError> { .single([]) }
    func loadMore() {}
}

final class LoomMediaTestContext: MediaModeTestContext, LoomUIContextProviding, LoomAppDataAccountProviding {
    var loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    let mediaContentSettings = ValuePromise(ContentSettingsConfiguration.default)
    private(set) lazy var loomAppData = LoomAppDataAccountBackend(engine: engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
    var storiesBlockedPeersContext: BlockedPeersContext { blockedPeersContext }
    var hasPremium = false
    override var isPremium: Bool { hasPremium }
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
    static func view(_ source: String, tokens: [String: Int] = [:], images: @escaping (String) -> LoomPixelImage? = { _ in nil }) throws -> any LoomPageView {
        var theme = LoomTheme.light
        theme.images = images
        theme.colors["background"] = .clear
        let view = LoomPlatformView.openPage(document: try LoomCompiler.compile("meta background = \"clear\"\n" + source, prelude: LoomPrelude.styled(tokens: tokens)), context: .init(theme: theme, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 60), trust: .app)
        view.updateNow()
        return view
    }

    static func pixels(_ view: any LoomPageView, scale: CGFloat) throws -> (bytes: [UInt8], width: Int) {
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
