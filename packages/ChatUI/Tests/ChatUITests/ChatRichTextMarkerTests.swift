import Foundation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomTelegram; import LoomTelegramAPI; import TelegramEngineBackend
import LoomUI
import PlatformServices
import XCTest
#if canImport(AppKit)
import LoomAppKit
#endif
import TelegramCore
import TelegramTheme
import InputTextView
import RichTextEditorCore
@testable import RichTextEditorViews
@testable import ChatUI
@testable import ChatInputPanel

final class ChatRichTextMarkerTests: XCTestCase {
    private func blocks(_ link: String) -> [RichTextOutgoingBlock] {
        var attributes = CharacterAttributes.plain
        attributes.bold = true
        attributes.link = link
        return [.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "Alice", attributes: attributes)]))]
    }

    private func rich(_ link: String) throws -> RichText {
        let page = try XCTUnwrap(richTextInstantPage(from: blocks(link), media: [:]))
        guard case let .paragraph(text) = page.blocks.first else { throw NSError(domain: "block", code: 1) }
        return text
    }

    private func plainEntities(_ blocks: [RichTextOutgoingBlock]) -> [MessageTextEntity] {
        guard case let .plain(_, entities) = composeRichMessage(from: blocks, media: [:]) else { XCTFail(); return [] }
        return entities
    }

    func testMarkersStylingWireEnumsAndRoundTrips() throws {
        XCTAssertEqual(try rich("tg://user?id=5000000000"), .textMentionName(text: .bold(.plain("Alice")), peerId: 5_000_000_000))
        XCTAssertEqual(try rich("tg://timestamp?t=1800000000"), .textDate(text: .bold(.plain("Alice")), date: 1_800_000_000, format: nil))
        for link in ["tg://user?id=0", "tg://user?id=-1", "tg://user?id=4503599627370496", "tg://timestamp?t=2147483648", "tg://timestamp?t=1800000000&f=x", "https://telegram.org"] {
            XCTAssertEqual(try rich(link), .url(text: .bold(.plain("Alice")), url: link, webpageId: nil))
        }

        let link = "https://telegram.org"
        let style = CharacterAttributes(bold: true, italic: true, underline: true, strikethrough: true, inlineCode: true, highlight: .white, link: link, spoiler: true)
        var configured = style; configured.button = ButtonRef(label: [TextRun(text: "Open")], action: .url(link), color: .danger, isLink: true)
        var blank = style; blank.button = ButtonRef(label: [TextRun(text: "Label")], action: .url(" \n"))
        let page = try XCTUnwrap(richTextInstantPage(from: [.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "Plain", attributes: style), TextRun(text: "\u{FFFC}", attributes: configured), TextRun(text: "\u{FFFC}", attributes: blank)]))], media: [:]))
        func styled(_ text: RichText, link: Bool) -> RichText {
            let f = RichText.bold(.italic(.underline(.strikethrough(.fixed(text)))))
            return .textSpoiler(text: link ? .url(text: .marked(f), url: "https://telegram.org", webpageId: nil) : f)
        }
        let button = InstantPageButton(text: .plain("Open"), action: .url(link), color: .danger, isLink: true)
        XCTAssertEqual(page.blocks, [.paragraph(.concat([styled(.plain("Plain"), link: true), styled(.textButton(button), link: true), styled(.plain("Label"), link: false)]))])

        let colors: [ReplyMarkupButton.Style.Color?] = [nil, .primary, .danger, .success]
        XCTAssertEqual(colors.map(buttonColor(from:)), [nil, .primary, .danger, .success])
        XCTAssertEqual(colors.map { replyMarkupColor(from: buttonColor(from: $0)) }, colors)
        let alignments: [InstantPageButtonRowAlignment] = [.justify, .left, .center, .right]
        XCTAssertEqual(alignments.map(buttonRowAlignment(from:)), [.justify, .left, .center, .right])
        XCTAssertEqual(alignments.map { instantPageRowAlignment(from: buttonRowAlignment(from: $0)) }, alignments)

        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5_000_000_000))
        XCTAssertTrue(plainEntities(blocks("tg://user?id=5000000000")).contains { $0.type == .TextMention(peerId: peerId) })
        XCTAssertTrue(plainEntities(blocks("tg://timestamp?t=1800000000")).contains { if case let .FormattedDate(_, value) = $0.type { return value == 1_800_000_000 }; return false })

        let formats: [MessageTextEntityType.DateTimeFormat?] = [nil, .relative, .full(timeFormat: .long, dateFormat: .long, dayOfWeek: true), .dateAndTime]
        for format in formats {
            let datePage = InstantPage(blocks: [.paragraph(.textDate(text: .plain("Tomorrow"), date: 1_800_000_000, format: format))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let output = richTextOutgoing(from: datePage)
            XCTAssertEqual(try XCTUnwrap(richTextInstantPage(from: output.blocks, media: output.media)).blocks, datePage.blocks)

            let entities = [MessageTextEntity(range: 0..<8, type: .FormattedDate(format: format, date: 1_800_000_000))]
            XCTAssertEqual(plainEntities(outgoingBlocks(fromSelection: richTextDocument(text: "Tomorrow", entities: entities).blocks)), entities)
        }
    }
}

extension ChatHistoryMediaModeTests {
    @available(macOS 12, *)
    func testInlineAndModalRichEditorsSharePaletteAndStockMediaTiles() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        let oldThemeContext = ChatLoomHistoryList.themeContext
        ChatLoomHistoryList.themeContext = { _ in .init(theme: .light, localize: { $0 }) }
        defer { ChatLoomHistoryList.themeContext = oldThemeContext }
        installChatHistoryTestHooks()

        let emptySession = EditorSession(context: context, initialDocument: nil, initialDraft: nil)
        let preview = try XCTUnwrap(ChatRichDraftEditorMount())
        let page = InstantPage(blocks: [.paragraph(.plain("Draft"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let root = preview.screen.view
        root.frame = CGRect(x: 0, y: 0, width: 320, height: preview.update(instantPage: page, width: 320, chatInteraction: nil, theme: theme))
        root.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(preview.editorResponder as? LoomView)
        let editorView = try mountedEditorView(in: preview)
        XCTAssertTrue(editorView.isDescendant(of: root) && canvas.isDescendant(of: editorView))
        XCTAssertEqual(editorView.convert(editorView.bounds, to: root).origin, CGPoint(x: 4, y: 6))
        XCTAssertEqual(editorView.convert(editorView.bounds, to: root).width, 312)
        let blocks = preview.currentOutgoing()
        _ = preview.relayout(width: 280)
        XCTAssertTrue(preview.editorResponder === canvas && preview.currentOutgoing() == blocks)
        let inlineAppearance = try XCTUnwrap(canvas.documentTextInput as? DocumentCanvasSession).editorAppearance
        XCTAssertEqual(inlineAppearance, emptySession.editor.canvas.editorAppearance)
        XCTAssertEqual(inlineAppearance.selectionFocused, theme.colors.accent.withAlphaComponent(0.7))
        XCTAssertEqual(inlineAppearance.buttonNeutralBlockLabel, theme.colors.text)

        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let mediaPreview = try XCTUnwrap(ChatRichDraftEditorMount())
        mediaPreview.maxContentHeight = { 700 }
        let mediaCanvas = try XCTUnwrap(mediaPreview.editorResponder as? LoomView), mediaRoot = mediaPreview.screen.view
        let window = UITestBootstrap.window(size: CGSize(width: 420, height: 700), deferred: false)
        defer { window.close() }
        window.mount(mediaRoot)
        let mediaPage = editableMediaPage()
        func layoutPreview(_ width: CGFloat, height: CGFloat) throws {
            mediaRoot.frame = NSRect(x: 0, y: 0, width: width, height: height)
            mediaRoot.layoutSubtreeIfNeeded(); try mountedEditorView(in: mediaPreview).layoutSubtreeIfNeeded()
        }
        try layoutPreview(320, height: mediaPreview.update(instantPage: mediaPage, width: 320, chatInteraction: interaction, theme: theme))
        try layoutPreview(320, height: mediaPreview.relayout(width: 320))
        let mediaEditor = try mountedEditorView(in: mediaPreview)
        let initialTiles = editableTiles(in: mediaEditor)
        XCTAssertEqual(initialTiles.count, 3)
        let single = try XCTUnwrap(initialTiles.min { $0.frame.minY < $1.frame.minY })
        XCTAssertEqual(single.frame.width, 312, accuracy: 0.5)
        guard case let .record(record)? = single.runtime.value(of: "media") else { return XCTFail() }
        XCTAssertEqual(record["kind"]?.asString, "visual"); XCTAssertFalse(single.isHidden)
        try layoutPreview(280, height: mediaPreview.relayout(width: 280)); try layoutPreview(280, height: mediaPreview.relayout(width: 280))
        XCTAssertTrue(editableTiles(in: mediaEditor).contains { $0 === single } && abs(single.frame.width - 272) < 0.5)
        try clickEditableTile(single, in: mediaEditor, window: window)
        XCTAssertGreaterThan(try XCTUnwrap(mediaCanvas.documentTextInput as? DocumentCanvasSession).selection.length, 0)
        XCTAssertTrue(deletesBackward(in: window))
        try layoutPreview(280, height: mediaPreview.relayout(width: 280))
        XCTAssertNil(single.superview); XCTAssertEqual(single.runtime.value(of: "media")?.isTruthy, false); XCTAssertEqual(editableTiles(in: mediaEditor).count, 2)

        let draft = richTextOutgoing(from: mediaPage), kept = mediaPreview.currentOutgoing()
        var pasted: [URL] = []
        interaction.presentPreviewSender = { urls, _, _, _ in pasted = urls }
        context.playbackWindow = window; defer { context.playbackWindow = nil }
        XCTAssertTrue(Platform.current.pasteboard.writeFileURLs([URL(fileURLWithPath: #filePath)]))
        XCTAssertEqual((mediaCanvas.documentTextInput as? DocumentCanvasSession)?.performCommand("paste:"), true)
        runMain { !pasted.isEmpty }
        XCTAssertEqual(pasted.map(\.lastPathComponent), ["ChatRichTextMarkerTests.swift"])
        XCTAssertEqual(mediaPreview.currentOutgoing(), kept)
        for startsBlank in [false, true] {
            ChatLoomHistoryList.themeContext = { _ in startsBlank ? nil : .init(theme: .light, localize: { $0 }) }
            let session = EditorSession(context: context, initialDocument: nil, initialDraft: draft)
            let ev = session.editor.view
            let w = UITestBootstrap.window(size: CGSize(width: 420, height: 700), deferred: false)
            defer { w.close() }
            w.mount(ev)
            func layout(_ width: CGFloat) { ev.frame = NSRect(x: 0, y: 0, width: width, height: 700); ev.needsLayout = true; ev.layoutSubtreeIfNeeded(); ev.layoutSubtreeIfNeeded() }
            layout(360); session.handleAppear(); layout(360)
            let tiles = editableTiles(in: ev)
            XCTAssertEqual(tiles.count, 3)
            let top = try XCTUnwrap(tiles.min { $0.frame.minY < $1.frame.minY })
            XCTAssertEqual(top.frame.size, NSSize(width: 360, height: 180))
            XCTAssertEqual(tiles.filter { $0.runtime.value(of: "media")?.isTruthy == true }.count, startsBlank ? 0 : 3)
            layout(280)
            XCTAssertTrue(editableTiles(in: ev).contains { $0 === top } && top.frame.size == NSSize(width: 280, height: 140))
            if startsBlank {
                XCTAssertEqual(top.runtime.root.kind, .spacer)
                ChatLoomHistoryList.themeContext = { _ in .init(theme: .dark, localize: { $0 }) }
                layout(300)
                XCTAssertTrue(editableTiles(in: ev).contains { $0 === top } && top.frame.size == NSSize(width: 300, height: 150) && top.runtime.value(of: "media")?.isTruthy == true)
            }
            try clickEditableTile(top, in: ev, window: w)
            XCTAssertTrue(session.editor.canvas.hasSelection && deletesBackward(in: w))
            layout(280); XCTAssertNil(top.superview); XCTAssertEqual(top.runtime.value(of: "media")?.isTruthy, false)
            let last = try XCTUnwrap(editableTiles(in: ev).last)
            try clickEditableTile(last, in: ev, window: w)
            XCTAssertTrue(deletesBackward(in: w))
            layout(280); XCTAssertNil(last.superview); XCTAssertEqual(editableTiles(in: ev).count, 1)
        }
    }

    func testTheFieldOfAnArticleGrowsWhenItsRoomIsKnownLater() throws {
        UITestBootstrap.install()
        installChatInputPanelHooksIfNeeded()
        let context = try makeLoomContext(), field = TextView_Interactions(), chat = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let composer = try XCTUnwrap(ChatInputDocumentComposer(frame: CGRect(x: 0, y: 0, width: 400, height: 50), chatInteraction: chat, textInteractions: field))
        composer.setRichDraft(editableMediaPage(), theme: theme)
        let draft = try XCTUnwrap(composer.richDraftPreview)
        XCTAssertEqual(draft.relayout(width: 320), 40)
        field.max_height = 500
        XCTAssertGreaterThan(draft.relayout(width: 320), 200)
    }

    @available(macOS 12, *)
    func testTheArticleEditorAsksOnlyBeforeItDropsAChangedMessage() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount()
        ChatLoomScreens.register()
        var calls: [Value] = [], ui = LoomUIContext(theme: .light, localize: { $0 })
        ui.libraries = LoomTelegramLibraries.registry()
        for name in ["ui.publish", "ui.confirm"] { ui.libraries.implementAction(name) { args, _ in calls.append(args[0]) } }
        let text = RichText.concat([.plain("Sent 😀 日本 "), .bold(.plain("bold")), .url(text: .plain("link"), url: "https://telegram.org", webpageId: nil), .fixed(.plain("code")), .marked(.plain("mark")), .superscript(.plain("2")), .textSpoiler(text: .plain("hidden")), .formula(latex: "x")])
        let cell = InstantPageTableCell(text: text, header: true, alignment: .center, verticalAlignment: .middle, colspan: 1, rowspan: 1)
        let sent = richTextOutgoing(from: InstantPage(blocks: [
            .heading(text: text, level: 2), .paragraph(text), .preformatted(text: .plain("let x = 1"), language: "swift"),
            .pullQuote(text: text, caption: text), .blockQuote(blocks: [.paragraph(text)], caption: text, collapsed: true),
            .list(items: [.text(text, nil, nil), .text(text, nil, true)], ordered: true),
            .table(title: .empty, rows: [.init(cells: [cell, cell]), .init(cells: [cell, cell])], bordered: true, striped: false, compact: false), .paragraph(.empty)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)), photos = richTextOutgoing(from: editableMediaPage()), message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1)
        for (editing, draft) in [(message, (photos.blocks + sent.blocks, photos.media)), (message, nil), (nil, nil)] as [(EngineRawMessage?, (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])?)] {
            let session = EditorSession(context: context, initialDocument: nil, initialDraft: draft, editing: editing.map(EngineMessage.init)), canvas = session.editor.canvas
            let modal = try XCTUnwrap(LoomScreens.modal("chat.rich_editor", environment: LoomUIEnvironment { ui }, account: context, state: ["isEditing": .bool(session.isEditing)], native: ["session": session]))
            _ = modal.screen.view
            session.handleAppear()
            session.editor.view.frame = NSRect(x: 0, y: 0, width: 360, height: 700)
            session.editor.view.layoutSubtreeIfNeeded()
            for change in [{}, { canvas.insert(" more", replacing: NSRange(location: NSNotFound, length: 0)) }, { canvas.undoManager?.undo() }] as [() -> Void] {
                change()
                modal.screen.onPublish?("close")
            }
        }
        XCTAssertEqual(calls, ["discard", "confirmDiscard", "discard", "discard", "confirmDiscard", "discard", "cancel", "cancel", "cancel"])
    }

    @available(macOS 12, *)
    func testTheArticleEditorAnswersWhenItsPageAsksToSend() throws {
        UITestBootstrap.install()
        let context = try sharedCardAccount(), session = EditorSession(context: context, initialDocument: nil, initialDraft: richTextOutgoing(from: editableMediaPage()))
        var answer: (String, [Value])?
        let call = LoomCall(trust: .app) { answer = ($0, $1) }, backend = LoomAppDataAccountBackend(engine: context.engine, hooks: .init(visibility: .never()))
        XCTAssertTrue(session.perform(try XCTUnwrap(LoomActionRequest(.prepareDraft, ["sendReady"])), call, backend))
        XCTAssertEqual(answer?.0, "sendReady"); XCTAssertEqual(answer?.1, [1, "needsPremium"])
        XCTAssertFalse(session.perform(try XCTUnwrap(LoomActionRequest(.stopMedia, [])), call, backend))
    }

    private func editableMediaPage() -> InstantPage {
        let caption = InstantPageCaption(text: .empty, credit: .empty)
        let photos = (1...3).map { index in
            let id = Int64(9_640_000 + index)
            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 400, height: 200), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        let blocks = photos.map { InstantPageBlock.image(id: $0.imageId, caption: caption, url: nil, webpageId: nil, spoiler: false) }
        return InstantPage(blocks: [blocks[0], .collage(items: Array(blocks.dropFirst()), caption: caption)], media: Dictionary(uniqueKeysWithValues: photos.map { ($0.imageId, EngineMedia($0)) }), isComplete: true, rtl: false, url: "", views: nil)
    }

    @available(macOS 12, *)
    private func mountedEditorView(in preview: ChatRichDraftEditorMount) throws -> LoomView {
        let root = preview.screen.view
        return try XCTUnwrap(root.nativeView(for: try XCTUnwrap(root.element(id: "rich-draft-editor"))) as? LoomView)
    }

    private func editableTiles(in view: LoomPlatformView) -> [LoomView] {
        (view as? LoomView).flatMap { $0.slotName == ChatLoomAttachmentPreview.identifier ? [$0] : nil } ?? view.subviews.flatMap { editableTiles(in: $0) }
    }

    private func deletesBackward(in window: TestWindow) -> Bool {
        #if canImport(AppKit)
        return window.firstResponder?.tryToPerform(NSSelectorFromString("deleteBackward:"), with: nil) == true
        #else
        return UITestBootstrap.key(51, [], characters: "\u{7F}", in: window).loomEvent.map(window.send) == true
        #endif
    }

    @available(macOS 12, *)
    private func clickEditableTile(_ tile: LoomView, in editorView: LoomPlatformView, window: TestWindow) throws {
        let editorPoint = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: editorView)
        let hit = try XCTUnwrap(editorView.hitTest(editorView.convert(editorPoint, to: editorView.superview)))
        XCTAssertFalse(hit === tile || hit.isDescendant(of: tile))
        let place = editorView.convert(editorPoint, to: nil)
        #if canImport(AppKit)
        hit.mouseDown(with: window.mouseEvent(.mouseDown, at: place).native()!)
        #else
        window.mouse(.mouseDown, at: place)
        window.mouse(.mouseUp, at: place)
        #endif
    }
}
