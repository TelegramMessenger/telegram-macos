import AppAnalytics
import PlatformServices; import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import RichTextEditorViews
import RichTextEditorCore
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import ChatCore
import FeatureNavigation
import InputDataUI
import Foundation; import InputTextView
import InstantPageRendering
import InputView
import LoomCore
import LoomUI

@available(macOS 12, *)
extension LoomView: @retroactive MediaGroupSliderSelectionProviding {
    public var currentMediaIndex: Int? { ArticleSlides.of(self)?.currentMedia?.index }
}

@available(macOS 12, *)
final class RichTextEditorCoordinator {
    static var cellHighlightColor: PlatformColor { presentation.colors.accent.withAlphaComponent(0.2) }

    static func menuIcon(_ resource: TelegramThemeImage) -> LoomImage { themeImage(resource) }

    static func presentEmojiPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: EmojiFileCache,
                                   in view: LoomView, element id: String, analyticsContext: AnalyticsContext) -> LoomPopoverHandle? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, state: ["input": true, "ignorePremium": true, "glassSurface": true]) as? LoomScreenController else { return nil }
        emojis.analyticsContext = origin
        emojis.onResult = { [weak editor, weak emojis] result in
            guard let editor else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            editor.makeEditorFirstResponder()
            if case let .record(record) = result, let file = emojis?.stickerFiles.file(record["file"]?.text ?? "") {
                cache.files["\(file.fileId.id)"] = file
                editor.canvas.insertEmoji(id: "\(file.fileId.id)", altText: file.customEmojiText ?? file.stickerText)
            } else if let text = result.asString { editor.canvas.commitText(text) }
        }
        return LoomPopovers.show(emojis, in: view, element: id)
    }

    private static func generateMedia(path: String, isFile: Bool = false, context: any AccountContextProtocol) -> Signal<(EngineRawMedia, String), NoError> {
        return Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: isFile), account: context.account, isSecretRelated: false)
    }

    private static func insertMedia(_ signal: Signal<(EngineRawMedia, String), NoError>, kind: String, into editor: RichTextEditorView,
                                    cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        disposable.set(analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
            guard let editor else { return }
            let mediaID = cache.store(media)
            editor.makeEditorFirstResponder()
            editor.insertMediaBlock(kind: kind, mediaID: mediaID)
        }))
    }

    private static let videoExtensions = Set(MediaFileKinds.filmExtensions + ["ts"])

    private static func isVideoURL(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased()) || MIMEType(url.path).hasPrefix("video/")
    }

    private static func presentOpenPanel(for window: AnyObject, context: any AccountContextProtocol, analyticsContext: AnalyticsContext,
                                         contentTypes: [String]? = ["public.image", "public.movie"], allowsMultipleSelection: Bool,
                                         completion: @escaping ([URL], AnalyticsContext) -> Void) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            let request = PlatformOpenPanelRequest(canChooseDirectories: false, allowsMultipleSelection: allowsMultipleSelection,
                                                   allowedContentTypeIdentifiers: contentTypes)
            var shown: PlatformPanel?
            var sheetPresentation: AnalyticsPresentation?
            Platform.current.filePanels.open(request, host: .sheet(window: window), willPresent: { panel in
                shown = panel
                Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: origin)
                sheetPresentation = origin.beginPresentation()
            }) { response in
                defer { sheetPresentation?.end() }
                withChatPresentation(context, context.peerId, inherited: origin) { current in
                    if let shown { Analytics.shared.screens.hideStandalone(owner: shown) }
                    guard let urls = response.value else { return FeatureFilePanelsHooks.announceFailure(of: response, for: (window as? PlatformWindow) ?? InputDataUIHooks.mainWindow()) }
                    completion(urls, current)
                }
            }
        }
    }

    static func presentImagePicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        guard let window = editor.view.window else { return }
        presentOpenPanel(for: window, context: context, analyticsContext: analyticsContext, allowsMultipleSelection: true) { urls, current in
            let urls = Array(urls.prefix(10))
            guard !urls.isEmpty else { return }
            if urls.count == 1 {
                let url = urls[0]
                let isVideo = isVideoURL(url)
                let media: Signal<(EngineRawMedia, String), NoError>
                if isVideo {
                    media = generateMedia(path: url.path, context: context)
                } else {
                    media = isolatedImageSignal(url) |> mapToSignal { image in
                        return image != nil ? generateMedia(path: url.path, context: context) : .complete()
                    }
                }
                insertMedia(media, kind: isVideo ? "video" : "image", into: editor, cache: cache, disposable: disposable, analyticsContext: current)
                return
            }
            insertMediaGroup(urls, into: editor, context: context, cache: cache, disposable: disposable, analyticsContext: current) { editor, mediaIDs in
                editor.makeEditorFirstResponder()
                editor.insertMediaGroup(kind: "collage", mediaIDs: mediaIDs)
            }
        }
    }

    static func presentFilePicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        guard let window = editor.view.window else { return }
        presentOpenPanel(for: window, context: context, analyticsContext: analyticsContext, contentTypes: nil, allowsMultipleSelection: false) { urls, current in
            guard let url = urls.first else { return }
            let media = generateMedia(path: url.path, isFile: true, context: context)
            insertMedia(media, kind: "file", into: editor, cache: cache, disposable: disposable, analyticsContext: current)
        }
    }

    static func presentLocationPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, interaction: ChatInteraction, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            interaction.selectLocation(analyticsContext: origin) { [weak editor] map in
                guard let editor else { return }
                withChatPresentation(context, context.peerId, inherited: origin) { _ in
                    let mediaID = cache.store(map)
                    editor.makeEditorFirstResponder()
                    editor.insertMediaBlock(kind: "map", mediaID: mediaID)
                }
            }
        }
    }

    static func presentAudioPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            FeatureFilePanelsHooks.filePanel(with: MediaFileKinds.soundExtensions, allowMultiple: false, for: context.window, analyticsContext: origin, completion: { [editor] paths in
                withChatPresentation(context, context.peerId, inherited: origin) { current in
                    guard let path = paths?.first else { return }
                    let media = generateMedia(path: path, context: context)
                    insertMedia(media, kind: "audio", into: editor, cache: cache, disposable: disposable, analyticsContext: current)
                }
            })
        }
    }

    static func installEmojiFrames(on editor: RichTextEditorView, context: any AccountContextProtocol,
                                   file: @escaping (String) -> TelegramMediaFile? = { _ in nil }) {
        editor.canvas.emojiFrameProvider = { [weak context] id, _ in
            guard let context, let fileId = Int64(id) else { return nil }
            let known = file(id)
            let still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
            guard let reg = EmojiFrames.register(fileId: fileId, file: known, context: context,
                                                 textColor: theme.colors.text,
                                                 resolveFile: { [weak context] fid in context?.inlinePacksContext.load(fileId: fid) ?? .single(nil) }) else { return nil }
            let mode = EmojiFramePlayback.loop.mode(still: still || reg.kind == .stillImage)
            return EditorEmojiFrame(key: reg.key, mode: mode, tint: reg.tint?.loomSRGBHex(uppercase: false),
                                    placeholder: reg.placeholder, dimensions: known?.dimensions?.size, registration: reg.registration)
        }
    }

    static func installSyntaxHighlighter(on editor: RichTextEditorView,
                                                theme: @escaping () -> TelegramPresentationTheme) {
        editor.registerSyntaxHighlighter { language, code, completion in
            let colors = SyntaxterTheme(colors: generateSyntaxThemeParams(theme(), bubbled: false, isIncoming: false))
            CodeSyntax.syntax(code: code, language: language, theme: colors) { highlighted in
                DispatchQueue.main.async { completion(highlighted.map { $0.spans.map { RichTextSyntaxToken(range: $0.range, color: $0.color) } }) }
            }
        }
    }

    private static func mediaContentSize(media: EngineRawMedia, width: CGFloat) -> CGSize {
        if let file = media as? TelegramMediaFile, file.isVideo,
           let dimensions = file.dimensions?.size, dimensions.width > 0, dimensions.height > 0 {
            return CGSize(width: width, height: floor(width * dimensions.height / dimensions.width))
        } else if media is TelegramMediaMap {
            return CGSize(width: width, height: floor(width * (120.0 / 320.0)))
        } else if let image = media as? TelegramMediaImage,
                  let dimensions = image.representations.last?.dimensions.size, dimensions.width > 0, dimensions.height > 0 {
            return CGSize(width: width, height: floor(width * dimensions.height / dimensions.width))
        } else {
            return ChatLayoutUtils.contentSize(for: media, with: width)
        }
    }

    private static func mediaBlockParameters(media: EngineRawMedia, size: CGSize) -> ChatMediaLayoutParameters? {
        guard let map = media as? TelegramMediaMap else { return nil }
        var width = max(1, Int(size.width * 2))
        var height = max(1, Int(size.height * 2))
        let maxWidth = 1280
        if width > maxWidth {
            height = Int(CGFloat(height) * CGFloat(maxWidth) / CGFloat(width))
            width = maxWidth
        }
        let resource = MapSnapshotMediaResource(map: map, width: Int32(width), height: Int32(height), zoom: 15)
        return ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: .make(theme: theme),
                                            automaticDownload: true, execute: {}, imageSize: size)
    }

    static func installMediaTiles(on editor: RichTextEditorView, context: any AccountContextProtocol, allowsBlank: Bool,
                                  media: @escaping (String) -> EngineRawMedia?, teardownOtherMedia: ((LoomHost) -> Void)? = nil) {
        var mountedMedia: [ObjectIdentifier: ChatLoomAttachmentPreview] = [:]

        func mount(_ media: EngineRawMedia, size: CGSize, spoiler: Bool, context: any AccountContextProtocol,
                   parameters: ChatMediaLayoutParameters? = nil) -> LoomView? {
            guard let preview = ChatLoomAttachmentPreview(context: context, allowsBlank: allowsBlank) else { return nil }
            mountedMedia[ObjectIdentifier(preview.view)] = preview
            preview.update(media: media, size: size, parameters: parameters, spoiler: spoiler)
            return preview.view
        }

        editor.registerMediaBlockViewProvider { [weak context] _, id, spoiler, width in
            guard let context, let media = media(id) else { return nil }
            let size = mediaContentSize(media: media, width: width)
            return mount(media, size: size, spoiler: spoiler, context: context, parameters: mediaBlockParameters(media: media, size: size))
        }
        editor.registerMediaBlockViewResize { view, width, maxHeight in
            guard let preview = mountedMedia[ObjectIdentifier(view)], let media = preview.media,
                  preview.canResizeEditorBlock else { return false }
            var size = mediaContentSize(media: media, width: width)
            size.height = min(size.height, maxHeight)
            preview.view.setFrameSize(size)
            return true
        }
        editor.registerMediaBlockViewTeardown { view in
            if let preview = mountedMedia.removeValue(forKey: ObjectIdentifier(view)) {
                preview.clear()
            } else {
                teardownOtherMedia?(view)
            }
        }
        editor.canvas.mediaGroupMosaic = { ids, width in
            let messages = ids.enumerated().compactMap { index, id -> EngineRawMessage? in
                guard let media = media(id) else { return nil }
                return EngineRawMessage(media, stableId: UInt32(truncatingIfNeeded: index + 1),
                                        messageId: EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: Namespaces.Message.Local, id: Int32(index)))
            }
            guard messages.count == ids.count, !messages.isEmpty else { return [] }
            let grouped = GroupedLayout(messages, type: .photoOrVideo)
            grouped.measure(CGSize(width: width, height: min(width, 320)), spacing: 2)
            return (0 ..< grouped.count).map { grouped.frame(at: $0) }
        }
        editor.registerMediaGroupTileProvider { [weak context] id, spoiler, size in
            guard let context, let media = media(id) else { return nil }
            return mount(media, size: size, spoiler: spoiler, context: context)
        }
    }

    static func makeSliderView(mediaIDs: [String], width: CGFloat, media: @escaping (String) -> EngineRawMedia?, context: any AccountContextProtocol, spoilers: [Bool] = [], view existingView: LoomView? = nil) -> LoomView? {
        installChatCoreHooksIfNeeded()
        let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: Namespaces.Media.LocalWebpage, id: 0), content: .Pending(0, nil))
        var medias: [InstantPageMedia] = []
        var height: CGFloat = 0
        for (i, mid) in mediaIDs.enumerated() {
            guard let media = media(mid) else { continue }
            let dim: CGSize
            if let image = media as? TelegramMediaImage, let d = largestImageRepresentation(image.representations)?.dimensions.size { dim = d }
            else if let file = media as? TelegramMediaFile, let d = file.dimensions?.size { dim = d }
            else { dim = CGSize(width: width, height: width) }
            height = max(height, dim.fitted(CGSize(width: width, height: 1200.0)).height)
            medias.append(InstantPageMedia(index: i, media: media, webpage: webpage, url: nil, caption: nil, credit: nil))
        }
        guard !medias.isEmpty else { return nil }
        if height <= 0 { height = 240 }
        let size = CGSize(width: width, height: height)
        let reused = ArticleSlides.of(existingView) == nil ? nil : existingView
        guard let view = reused ?? ArticleSlides.make(frame: CGRect(origin: .zero, size: size)), let slides = ArticleSlides.of(view) else { return nil }
        let previousIndex = slides.currentMedia?.index
        let previousMedia = slides.currentMedia?.media
        view.setFrameSize(size)
        slides.cornerRadius = 0
        slides.configure(medias: medias, context: context, config: { media, _, index, _ in
            let parent = EngineRawMessage(media._asMedia(), stableId: .random(in: .min ... .max),
                                          messageId: EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: Namespaces.Message.Local, id: 0))
            let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: theme)
            let parameters = ChatMediaGalleryParameters(showMedia: { _ in }, showMessage: { _ in },
                                                        presentation: presentation, media: media._asMedia(), automaticDownload: true)
            parameters.forceSpoiler = spoilers.indices.contains(index) && spoilers[index]
            return (EngineMessage(parent), parameters)
        }, size: size)
        if let previousIndex {
            let index = previousMedia.flatMap { previous in
                (medias.first(where: { $0.index == previousIndex && $0.media.isEqual(to: previous) })
                    ?? medias.first(where: { $0.media.isEqual(to: previous) }))?.index
            } ?? medias.last(where: { $0.index <= previousIndex })?.index ?? medias[0].index
            slides.select(index)
        }
        return view
    }

    static func presentEditorContextMenu(_ editor: RichTextEditorView, media: EditorMediaContext?, hasSelection: Bool, event: PlatformInputEvent, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { _ in
            let focused: (@escaping () -> Void) -> () -> Void = { apply in
                {
                    editor.makeEditorFirstResponder()
                    apply()
                }
            }
            var actions: [String: () -> Void] = [
                "cut": focused { editor.canvas.cut() },
                "copy": focused { editor.canvas.copySelectionToPasteboard() },
                "paste": focused { editor.canvas.pasteFromPasteboard() },
                "selectAll": focused { editor.selectAll() },
                "bold": focused { editor.canvas.toggleBold() },
                "italic": focused { editor.canvas.toggleItalic() },
                "underline": focused { editor.canvas.toggleUnderline() },
                "strikethrough": focused { editor.canvas.toggleStrikethrough() },
                "link": { presentLinkPrompt(editor, context: context) },
                "spoiler": focused { editor.canvas.toggleSpoiler() },
                "body": focused { editor.canvas.setParagraphStyle(.body) },
                "editFormula": { presentLatexPrompt(editor, context: context) },
                "setLanguage": { presentCodeLanguagePrompt(editor, context: context) },
                "inlineButton": { presentNewButtonSheet(editor, isBlockPill: false, context: context) },
            ]
            if let media {
                let isGroup = media.kind == "collage" || media.kind == "slideshow"
                actions["addMedia"] = {
                    presentAddToGroupPicker(editor, context: context, cache: cache, disposable: disposable,
                                            groupID: isGroup ? media.blockID : nil, convertBlockID: isGroup ? nil : media.blockID, analyticsContext: analyticsContext)
                }
                actions["showAsSlider"] = { editor.setMediaGroupKind(groupID: media.blockID, kind: "slideshow") }
                actions["showAsCollage"] = { editor.setMediaGroupKind(groupID: media.blockID, kind: "collage") }
                actions["removeMedia"] = { editor.removeMediaBlock(blockID: media.blockID) }
            }
            var facts: [String: Value] = [
                "selection": .bool(hasSelection),
                "formula": .bool(editor.canvas.currentFormula() != nil),
                "codeBlock": .bool(editor.canvas.isCaretInCodeBlock()),
                "inlineButton": .bool(editor.canvas.canInsertInlineButton),
                "media": media.map { .record(["kind": .string($0.kind)]) } ?? .null,
                "table": tableFacts(editor),
            ]
            if editor.isCaretInTable {
                for (id, apply) in tableActions(editor) {
                    actions[id] = focused(apply)
                }
            }
            LoomMenuHost.present(toolbarItems("editorMenu", facts: facts, actions: actions), event: event, for: editor.view)
        }
    }

    static func presentEditorMenu(_ editor: RichTextEditorView, request: RichTextEditorMenuRequest) {
        let items = LoomMenuHost.items(RichTextEditorMenuRequest.document, bundle: RichTextEditorMenuRequest.bundle,
                                       data: request.facts, handler: "menu") { request.pick($0.text) }
        applyEditorGlyphs(items)
        LoomMenuHost.present(items, event: request.event, for: editor.view)
    }

    private static let menus = ChatPresentationDocument("chat.richtext.menu", bundle: .module)

    static func formatMenuItems(_ editor: RichTextEditorView, premium: Bool,
                                action: (@escaping () -> Void) -> () -> Void, prompts: [String: () -> Void]) -> [ContextMenuItem] {
        let state = editor.canvas.currentCharacterFormatState()
        var actions: [String: () -> Void] = [
            "bold": { editor.canvas.toggleBold() },
            "italic": { editor.canvas.toggleItalic() },
            "underline": { editor.canvas.toggleUnderline() },
            "strikethrough": { editor.canvas.toggleStrikethrough() },
            "code": { editor.canvas.toggleInlineCode() },
            "spoiler": { editor.canvas.toggleSpoiler() },
        ]
        for style in ParagraphStyleName.allCases { actions[style.rawValue] = { editor.canvas.setParagraphStyle(style) } }
        return toolbarItems("formatMenu", facts: [
            "premium": .bool(premium),
            "style": editor.canvas.currentParagraphFormatState().style.map { .string($0.rawValue) } ?? .null,
            "bold": .bool(state.bold), "italic": .bool(state.italic), "underline": .bool(state.underline),
            "strikethrough": .bool(state.strikethrough), "code": .bool(state.inlineCode), "spoiler": .bool(state.spoiler),
            "inlineButton": .bool(editor.canvas.canInsertInlineButton && !editor.canvas.hasStructuralTableSelection), "buttonRow": .bool(editor.canvas.canInsertButtonRow),
        ], actions: actions.mapValues(action).merging(prompts) { $1 })
    }

    static func quoteMenuItems(_ editor: RichTextEditorView, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        let transforms = [
            "codeBlock": { editor.canvas.makeCodeBlock() },
            "pullQuote": { editor.canvas.makePullQuote() },
            "blockQuote": { editor.canvas.wrapInBlockQuote() },
        ]
        let commands = Dictionary(uniqueKeysWithValues: transforms.keys.map { id in
            (id, action {
                for phase in ["before", "after"] {
                    let step = menus.value("quoteTransform", [[
                        "command": .string(id), "phase": .string(phase),
                        "inCodeBlock": .bool(editor.canvas.isCaretInCodeBlock()),
                        "inPullQuote": .bool(editor.canvas.currentParagraphFormatState().isPullQuote),
                    ]], slot: "items")?.asString
                    if let step { transforms[step]?() }
                }
            })
        })
        return toolbarItems("quoteMenu", facts: ["inTable": .bool(editor.isCaretInTable)], actions: commands)
    }

    static func attachMenuItems(_ editor: RichTextEditorView, premium: Bool, actions: [String: () -> Void]) -> [ContextMenuItem] {
        toolbarItems("attachMenu", facts: ["inTable": .bool(editor.isCaretInTable), "premium": .bool(premium)], actions: actions)
    }

    static func listMenuItems(_ editor: RichTextEditorView, premium: Bool, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        let list: String
        switch editor.canvas.currentParagraphFormatState().list {
        case .none: list = "none"
        case let .marker(marker): list = marker.rawValue
        case .mixed: list = "mixed"
        }
        let actions: [String: () -> Void] = [
            "list:none": { editor.canvas.setList(nil) },
            "list:bullet": { editor.canvas.setList(.bullet) },
            "list:ordered": { editor.canvas.setList(.ordered) },
            "list:checklist": { editor.canvas.setList(.checklist) },
            "indent": { editor.canvas.indent() },
            "outdent": { editor.canvas.outdent() },
        ]
        return toolbarItems("listMenu", facts: ["premium": .bool(premium), "list": .string(list), "inTable": .bool(editor.isCaretInTable)],
                            actions: actions.mapValues(action))
    }

    static func tableMenuItems(_ editor: RichTextEditorView, premium: Bool, action: (@escaping () -> Void) -> () -> Void) -> [ContextMenuItem] {
        var actions = tableActions(editor)
        actions["insertTable"] = { editor.canvas.insertTable(rows: 2, columns: 2) }
        return toolbarItems("tableMenu", facts: ["premium": .bool(premium), "table": tableFacts(editor)], actions: actions.mapValues(action))
    }

    private static func toolbarItems(_ handler: String, facts: [String: Value], actions: [String: () -> Void]) -> [ContextMenuItem] {
        let items = documentMenuItems(handler, facts: facts, actions: actions)
        applyEditorGlyphs(items)
        return items
    }

    private static func tableFacts(_ editor: RichTextEditorView) -> Value {
        guard editor.isCaretInTable else { return .null }
        return ["bordered": .bool(editor.isCaretTableBordered), "compact": .bool(editor.isCaretTableCompact)]
    }

    private static func tableActions(_ editor: RichTextEditorView) -> [String: () -> Void] {
        let hl = cellHighlightColor
        return [
            "insertAbove": { editor.canvas.insertTableRowAbove() },
            "insertBelow": { editor.canvas.insertTableRowBelow() },
            "insertLeft": { editor.canvas.insertTableColumnLeft() },
            "insertRight": { editor.canvas.insertTableColumnRight() },
            "highlight": { editor.setTableCellHighlight(hl) },
            "removeHighlight": { editor.removeTableCellHighlight() },
            "alignLeft": { editor.canvas.setTableColumnAlignment(.left) },
            "alignCenter": { editor.canvas.setTableColumnAlignment(.center) },
            "alignRight": { editor.canvas.setTableColumnAlignment(.right) },
            "borders": { editor.canvas.toggleTableBordered() },
            "compact": { editor.canvas.toggleTableCompact() },
            "deleteRow": { editor.canvas.deleteTableRow() },
            "deleteColumn": { editor.canvas.deleteTableColumn() },
        ]
    }

    private static func documentMenuItems(_ handler: String, facts: [String: Value], actions: [String: () -> Void]) -> [ContextMenuItem] {
        LoomMenuHost.items(menus.value(handler, [.record(LoomRecord(facts))], slot: "items") ?? .list([])) { actions[$0.text]?() }
    }

    private static func applyEditorGlyphs(_ items: [ContextMenuItem]) {
        for item in items {
            if let glyph = (item.rowFields["glyph"] as? Value)?.asString, let image = TelegramThemeImage(rawValue: glyph) {
                item.templateImage = menuIcon(image)
            }
            if item.locked { item.lockImage = menuIcon(.iconMenuStar) }
            if let submenu = item.documentSubmenu {
                applyEditorGlyphs(submenu.items)
            }
        }
    }

    private static func insertMediaGroup(_ urls: [URL], into editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache,
                                         disposable: MetaDisposable, analyticsContext: AnalyticsContext,
                                         canApply: @escaping (RichTextEditorView) -> Bool = { _ in true },
                                         apply: @escaping (RichTextEditorView, [String]) -> Void) {
        let signals = urls.map { generateMedia(path: $0.path, context: context) }
        disposable.set(analyticsContext.preservingPresentation(combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak editor] results in
            guard let editor, canApply(editor) else { return }
            apply(editor, results.map { cache.store($0.0) })
        }))
    }

    static func presentAddToGroupPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, groupID: String?, convertBlockID: String?, analyticsContext: AnalyticsContext) {
        let targetBlockID = groupID ?? convertBlockID
        let targetTileIndex: Int? = groupID == nil ? nil : 0
        let matchesTarget: (RichTextEditorView, String) -> Bool = { $0.mediaID(forBlock: targetBlockID ?? "", tileIndex: targetTileIndex) == $1 }
        guard let window = editor.view.window, let targetBlockID,
              let originalMediaID = editor.mediaID(forBlock: targetBlockID, tileIndex: targetTileIndex) else { return }
        presentOpenPanel(for: window, context: context, analyticsContext: analyticsContext, allowsMultipleSelection: true) { urls, current in
            let urls = Array(urls.prefix(10))
            guard !urls.isEmpty, matchesTarget(editor, originalMediaID) else { return }
            insertMediaGroup(urls, into: editor, context: context, cache: cache, disposable: disposable, analyticsContext: current,
                             canApply: { matchesTarget($0, originalMediaID) }) { editor, mediaIDs in
                editor.makeEditorFirstResponder()
                if let groupID {
                    editor.addMediaToGroup(groupID: groupID, mediaIDs: mediaIDs)
                } else if let convertBlockID {
                    editor.convertMediaToGroup(blockID: convertBlockID, kind: "collage", addingMediaIDs: mediaIDs)
                }
            }
        }
    }

    static func presentLinkPrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        guard !editor.canvas.hasStructuralTableSelection else { return }
        LoomScreens.open(
            "input.urlformatter",
            context: context,
            state: [
                "text": .string(editor.canvas.selectedText()),
                "defaultURL": editor.canvas.currentLink().map(Value.string) ?? .null,
                "hosts": .list([]),
            ],
            presentation: .modal,
            onResult: { [weak editor] result in
                guard let editor, case let .record(fields) = result, let text = fields["text"]?.asString else { return }
                editor.makeEditorFirstResponder()
                editor.canvas.applyLink(text: text, url: fields["url"]?.asString)
            }
        )
    }

    static func presentLatexPrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        guard !editor.canvas.hasStructuralTableSelection else { return }
        guard let base = InputDataUIHooks.loomEnvironment(theme),
              let controller = LoomScreens.modal(
                  "chat.rich_editor.formula",
                  environment: base,
                  state: ["latex": .string(editor.canvas.currentFormula() ?? "")],
                  onResult: { [weak editor] result in
                      guard let editor, let latex = result.asString else { return }
                      editor.makeEditorFirstResponder()
                      editor.canvas.insertFormula(latex: latex)
                  }
              ) else { return }
        LoomScreens.present(controller, for: context.window)
    }

    static func presentCodeLanguagePrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        LoomScreens.open(
            "chat.rich_editor.code_language",
            context: context,
            state: ["language": .string(editor.canvas.caretCodeBlockLanguage() ?? "")],
            presentation: .modal,
            onResult: { [weak editor] result in
                editor?.canvas.setCodeBlockLanguage(result.asString)
                editor?.makeEditorFirstResponder()
            }
        )
    }

    static func presentNewButtonSheet(_ editor: RichTextEditorView, isBlockPill: Bool, context: any AccountContextProtocol) {
        let seed: ButtonRef
        if isBlockPill {
            seed = ButtonRef(label: [], action: .url(""))
        } else {
            let label = editor.canvas.selectedText()
            seed = ButtonRef(label: label.isEmpty ? [] : [.init(text: label)], action: .url(""))
        }
        presentButtonEditor(editor, button: seed, isBlockPill: isBlockPill, showsDelete: false,
                            context: context) { [weak editor] updated in
            guard let editor, let updated else { return }
            editor.makeEditorFirstResponder()
            if isBlockPill {
                editor.canvas.insertButtonRow(with: updated)
            } else {
                editor.canvas.insertInlineButton(with: updated)
            }
        }
    }

    static func presentButtonEditor(_ editor: RichTextEditorView, button: ButtonRef, isBlockPill: Bool,
                                    showsDelete: Bool = true,
                                    context: any AccountContextProtocol, completion: @escaping (ButtonRef?) -> Void) {
        let fields = ChatRichTextButtonDraft.fields(button, block: isBlockPill, delete: showsDelete)
        LoomScreens.open("chat.rich_editor.inline_button", context: context, state: fields, native: [
            "media": { element, _ in RichTextButtonPreview.control(element, button: button) } as LoomNativeControlFactory,
            "mediaMeasure": { element, width in RichTextButtonPreview.parse(element.style.image) == nil ? nil : CGSize(width: width, height: 32) } as LoomNativeControlMeasure
        ]) { [weak editor] result in
            let updated = ChatRichTextButtonDraft.applying(result, to: button)
            completion(updated)
            if updated != nil { editor?.makeEditorFirstResponder() }
        }
    }

    static func presentMediaTileMenu(_ editor: RichTextEditorView, context ctx: MediaControlsContext,
                                     tileIndex: Int, event: PlatformInputEvent?, accountContext context: any AccountContextProtocol,
                                     cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { _ in
            let isGroup = (ctx.kind == .collage || ctx.kind == .slider)
            guard let tileIndex = editor.mediaTileIndex(forBlock: ctx.blockID, controlIndex: tileIndex) else { return }
            let tileArg: Int? = isGroup ? tileIndex : nil
            guard let mediaID = editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) else { return }
            let isImage = if case .image? = cache.media[mediaID] { true } else { false }
            let isVideo = if case let .file(file)? = cache.media[mediaID] { file.isVideo } else { false }
            let on = editor.isMediaSpoiler(blockID: ctx.blockID, tileIndex: tileArg)
            let items = documentMenuItems("tileMenu", facts: ["image": .bool(isImage), "video": .bool(isVideo), "spoiler": .bool(on)], actions: [
                "edit": {
                    presentMediaEditor(editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, mediaID: mediaID,
                                       accountContext: context, cache: cache, disposable: disposable, analyticsContext: analyticsContext)
                },
                "spoiler": {
                    guard editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) == mediaID else { return }
                    editor.makeEditorFirstResponder()
                    editor.setMediaSpoiler(blockID: ctx.blockID, tileIndex: tileArg, spoiler: !on)
                },
                "replace": {
                    presentReplacePicker(editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, originalMediaID: mediaID,
                                         accountContext: context, cache: cache, disposable: disposable, analyticsContext: analyticsContext)
                },
                "delete": {
                    guard editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) == mediaID else { return }
                    if isGroup {
                        editor.makeEditorFirstResponder()
                        editor.removeCollageTile(groupID: ctx.blockID, index: tileIndex)
                    } else {
                        editor.removeMediaBlock(blockID: ctx.blockID)
                    }
                }
            ])
            if let event = event ?? Platform.current.input.currentEvent {
                LoomMenuHost.present(items, event: event, for: editor.view)
            }
        }
    }

    private static func presentReplacePicker(_ editor: RichTextEditorView, ctx: MediaControlsContext,
                                             tileIndex: Int, isGroup: Bool, originalMediaID: String, accountContext context: any AccountContextProtocol,
                                             cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        guard let window = editor.view.window,
              editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == originalMediaID else { return }
        presentOpenPanel(for: window, context: context, analyticsContext: analyticsContext, allowsMultipleSelection: false) { urls, current in
            guard let url = urls.first,
                  editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == originalMediaID else { return }
            let replacement = generateMedia(path: url.path, context: context) |> deliverOnMainQueue
            disposable.set(current.preservingPresentation(replacement).start(next: { [weak editor] media, _ in
                guard let editor else { return }
                replaceMedia(originalMediaID, with: media, in: editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, cache: cache)
            }))
        }
    }

    private static func replaceMedia(_ mediaID: String, with media: EngineRawMedia, in editor: RichTextEditorView, ctx: MediaControlsContext,
                                     tileIndex: Int, isGroup: Bool, cache: MediaFileCache) {
        guard editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID else { return }
        let newID = cache.store(media)
        editor.makeEditorFirstResponder()
        if isGroup { editor.canvas.replaceGroupMedia(groupID: ctx.blockID, index: tileIndex, newMediaID: newID) }
        else { editor.canvas.replaceMedia(blockID: ctx.blockID, newMediaID: newID) }
    }

    private static func presentMediaEditor(_ editor: RichTextEditorView, ctx: MediaControlsContext,
                                           tileIndex: Int, isGroup: Bool, mediaID: String,
                                           accountContext context: any AccountContextProtocol,
                                           cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            guard editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID,
                  case let .image(image)? = cache.media[mediaID],
                  let resource = image.representationForDisplayAtSize(PixelDimensions(1280, 1280))?.resource else { return }
            let operation = DisposableSet()
            disposable.set(operation)
            operation.add(origin.preservingPresentation(context.engine.resources.fetch(reference: .standalone(resource: resource), userLocation: .other, userContentType: .image)).start())
            let editedMedia = context.engine.resources.data(resource: EngineMediaResource(resource))
                |> filter { $0.isComplete }
                |> take(1)
                |> deliverOnMainQueue
                |> mapToSignal { [weak editor] data -> Signal<EngineRawMedia, NoError> in
                    withChatPresentation(context, context.peerId, inherited: origin) { current in
                        guard let editor,
                              editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID,
                              let path = EngineMediaBoxContent.temporaryCopy(path: data.storagePath, fileName: "image.\(kMediaImageExt)") else { return .complete() }
                        let url = URL(fileURLWithPath: path)
                        let editResult = ChatNavigationHooks.editImageObserved(context, url, nil, analyticsContext: current)
                        return current.preservingPresentation(editResult |> take(1) |> deliverOnMainQueue
                            |> mapToSignal { [weak editor] new, _ -> Signal<EngineRawMedia, NoError> in
                                withChatPresentation(context, context.peerId, inherited: origin) { current in
                                    guard let editor, new != url,
                                          editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID else { return .complete() }
                                    return current.preservingPresentation(generateMedia(path: new.path, context: context) |> map { $0.0 } |> deliverOnMainQueue)
                                }
                            })
                    }
                }
            operation.add(origin.preservingPresentation(editedMedia).start(next: { [weak editor] media in
                guard let editor else { return }
                replaceMedia(mediaID, with: media, in: editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, cache: cache)
            }))
        }
    }
}

@available(macOS 12, *)
func richTextBlocksFromInAppPasteboard() -> [Block]? {
    guard let data = Platform.current.pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")) else { return nil }
    let decoder = EngineAdaptedPostboxDecoder()
    guard let state = try? decoder.decode(ChatTextInputState.self, from: data), !state.inputText.isEmpty else { return nil }
    return richTextDocument(text: state.inputText, entities: state.messageTextEntities()).blocks
}

@available(macOS 12, *)
final class EmojiFileCache {
    var files: [String: TelegramMediaFile] = [:]
}

@available(macOS 12, *)
final class MediaFileCache {
    var media: [String: EngineMedia] = [:]

    func store(_ value: EngineRawMedia) -> String {
        let id = "media-\(UInt32.random(in: .min ... .max))"
        media[id] = EngineMedia(value)
        return id
    }
}
