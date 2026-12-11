import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import UniformTypeIdentifiers
import TelegramCore
import Postbox
import RichTextEditorViews
import RichTextEditorCore
import InAppSettings
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import ChatHistoryModel
import AlertsUI
import FilePanelHooks
import InputDataUI
import InputTextView
import InstantPageRendering
import LocalAnimations
import InputView
import LoomCore

@available(macOS 12, *)
extension InstantPageV2SlideshowView: MediaGroupSliderSelectionProviding {}

@available(macOS 12, *)
extension ChatInteractiveContentView: RichTextMediaBlockResizing {
    public func resizeMediaBlock(toWidth width: CGFloat, maxHeight: CGFloat) -> Bool {
        guard let media = media, parent == nil, parameters?.forceSpoiler != true else { return false }
        var size = RichTextEditorCoordinator.mediaContentSize(media: media, width: width)
        size.height = min(size.height, maxHeight)
        parameters?.makeLabelsForWidth(width)
        cachesImageTransform = false
        setContent(size: size, animated: false)
        update(size: size)
        layout()
        return true
    }
}

@available(macOS 12, *)
public final class RichTextEditorCoordinator {
    static var cellHighlightColor: NSColor { presentation.colors.accent.withAlphaComponent(0.2) }

    static func menuIcon(_ image: NSImage) -> (NSColor, ContextMenuItem) -> AppMenuItemImageDrawable {
        return { color, _ in
            let view = RichTextMenuIcon(image)
            view.setColor(color)
            return view
        }
    }

    static func menuIcon(_ resource: TelegramThemeImage) -> (NSColor, ContextMenuItem) -> AppMenuItemImageDrawable {
        return menuIcon(TelegramThemeHooks.shared.image(resource))
    }

    static func presentEmojiPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: EmojiFileCache, from control: Control, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let emojis = ChatInputAppActions.makeEmojiPickerObserved(context, analyticsContext: origin, sendAnimatedEmoji: { [weak editor] sticker, _, _, _, _ in
            guard let editor else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            let file = sticker.file._parse()
            cache.files["\(file.fileId.id)"] = file
            editor.makeEditorFirstResponder()
            editor.insertEmoji(id: "\(file.fileId.id)", altText: file.customEmojiText ?? file.stickerText)
        }, sendEmoji: { [weak editor] emoji, _ in
            guard let editor else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            editor.makeEditorFirstResponder()
            editor.insertText(emoji)
        }) else { return }
        showPopover(for: control, with: emojis)
    }

    static func presentImagePicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let window = editor.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: origin)
        let sheetPresentation = origin.beginPresentation()
        panel.beginSheetModal(for: window) { [editor, panel] response in
            defer { sheetPresentation.end() }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
            guard response == .OK else { return }
            let urls = Array(panel.urls.prefix(10))
            guard !urls.isEmpty else { return }
            if urls.count == 1 {
                let url = urls[0]
                let isVideo = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .movie) ?? false
                if isVideo {
                    disposable.set(current.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: url.path, isFile: false),
                                                                                       account: context.account, isSecretRelated: false)
                                                                  |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
                        guard let editor else { return }
                        let mediaID = "media-\(arc4random())"
                        cache.media[mediaID] = media
                        editor.makeEditorFirstResponder()
                        editor.insertMediaBlock(kind: "video", mediaID: mediaID)
                    }))
                } else {
                    disposable.set(current.preservingPresentation(isolatedImageSignal(url) |> mapToSignal { image -> Signal<(Media, String), NoError> in
                        guard image != nil else { return .complete() }
                        return Sender.generateMedia(for: MediaSenderContainer(path: url.path, isFile: false), account: context.account, isSecretRelated: false)
                    }
                                                                  |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
                        guard let editor else { return }
                        let mediaID = "media-\(arc4random())"
                        cache.media[mediaID] = media
                        editor.makeEditorFirstResponder()
                        editor.insertMediaBlock(kind: "image", mediaID: mediaID)
                    }))
                }
                return
            }
            let signals = urls.map { url in
                Sender.generateMedia(for: MediaSenderContainer(path: url.path, isFile: false),
                                     account: context.account, isSecretRelated: false)
            }
            disposable.set(current.preservingPresentation(combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak editor] results in
                guard let editor else { return }
                var mediaIDs: [String] = []
                for (media, _) in results {
                    let mediaID = "media-\(arc4random())"
                    cache.media[mediaID] = media
                    mediaIDs.append(mediaID)
                }
                editor.makeEditorFirstResponder()
                editor.insertMediaGroup(kind: "collage", mediaIDs: mediaIDs)
            }))
        }
    }

    static func presentFilePicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let window = editor.window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: origin)
        let sheetPresentation = origin.beginPresentation()
        panel.beginSheetModal(for: window) { [editor, panel] response in
            defer { sheetPresentation.end() }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
            guard response == .OK, let url = panel.url else { return }
            disposable.set(current.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: url.path, isFile: true),
                                                                               account: context.account, isSecretRelated: false)
                                                          |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
                guard let editor else { return }
                let mediaID = "media-\(arc4random())"
                cache.media[mediaID] = media
                editor.makeEditorFirstResponder()
                editor.insertMediaBlock(kind: "file", mediaID: mediaID)
            }))
        }
    }

    static func presentLocationPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, interaction: ChatInteraction, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        ChatNavigationHooks.shared.showLocationSelectorObserved(interaction, { [weak editor] map in
            guard let editor else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            let mediaID = "media-\(arc4random())"
            cache.media[mediaID] = map
            editor.makeEditorFirstResponder()
            editor.insertMediaBlock(kind: "map", mediaID: mediaID)
        }, context.window, analyticsContext: origin)
    }

    static func presentAudioPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        FeatureFilePanelsHooks.filePanel(with: ["mp3", "m4a", "aac", "flac", "ogg", "wav", "opus"], allowMultiple: false, for: context.window, analyticsContext: origin, completion: { [editor] paths in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            guard let path = paths?.first else { return }
            disposable.set(current.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: false),
                                                                               account: context.account, isSecretRelated: false)
                                                          |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
                guard let editor else { return }
                let mediaID = "media-\(arc4random())"
                cache.media[mediaID] = media
                editor.makeEditorFirstResponder()
                editor.insertMediaBlock(kind: "audio", mediaID: mediaID)
            }))
        })
    }

    public static func installSyntaxHighlighter(on editor: RichTextEditorView,
                                                theme: @escaping () -> TelegramPresentationTheme) {
        editor.registerSyntaxHighlighter { language, code, completion in
            ChatInputUIHooks.shared.highlightRichTextSyntax(language, code, theme, completion)
        }
    }

    fileprivate static func mediaContentSize(media: Media, width: CGFloat) -> NSSize {
        if let file = media as? TelegramMediaFile, file.isVideo,
           let dimensions = file.dimensions?.size, dimensions.width > 0, dimensions.height > 0 {
            return NSMakeSize(width, floor(width * dimensions.height / dimensions.width))
        } else if media is TelegramMediaMap {
            return NSMakeSize(width, floor(width * (120.0 / 320.0)))
        } else if let image = media as? TelegramMediaImage,
                  let dimensions = image.representations.last?.dimensions.size, dimensions.width > 0, dimensions.height > 0 {
            return NSMakeSize(width, floor(width * dimensions.height / dimensions.width))
        } else {
            return ChatLayoutUtils.contentSize(for: media, with: width)
        }
    }

    public static func makeMediaContentView(media: Media, width: CGFloat, spoiler: Bool = false, context: any AccountContextProtocol, interaction: ChatInteraction) -> NSView {
        let parameters: ChatMediaLayoutParameters
        let size = mediaContentSize(media: media, width: width)
        if let file = media as? TelegramMediaFile {
            parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction,
                                                          presentation: .make(theme: theme), automaticDownload: true,
                                                          isIncoming: false, autoplayMedia: AutoplayMediaPreferences.defaultSettings)
        } else if let map = media as? TelegramMediaMap {
            var pw = max(1, Int(size.width * 2)); var ph = max(1, Int(size.height * 2))
            let maxW = 1280
            if pw > maxW { ph = Int(CGFloat(ph) * CGFloat(maxW) / CGFloat(pw)); pw = maxW }
            let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(pw), height: Int32(ph), zoom: 15)
            parameters = ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: .make(theme: theme),
                                                      automaticDownload: true, execute: {}, imageSize: size)
        } else {
            parameters = ChatMediaLayoutParameters(presentation: .make(theme: theme), media: media)
        }
        parameters.makeLabelsForWidth(width)
        parameters.forceSpoiler = spoiler
        let view: ChatMediaContentView
        if media is TelegramMediaImage {
            view = RichTextEditorImageContentView(frame: NSRect(origin: .zero, size: size))
        } else {
            view = ChatLayoutUtils.contentNode(for: media).init(frame: NSRect(origin: .zero, size: size))
        }
        view.update(with: media, size: size, context: context, parent: nil, parameters: parameters, animated: false)
        return view
    }

    public static func makeCollageTileView(media: Media, size: NSSize, spoiler: Bool = false, context: any AccountContextProtocol, interaction: ChatInteraction) -> NSView {
        let parameters: ChatMediaLayoutParameters
        if let file = media as? TelegramMediaFile {
            parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: false, chatInteraction: interaction,
                                                          presentation: .make(theme: theme), automaticDownload: true,
                                                          isIncoming: false, autoplayMedia: AutoplayMediaPreferences.defaultSettings)
        } else {
            parameters = ChatMediaLayoutParameters(presentation: .make(theme: theme), media: media)
        }
        parameters.makeLabelsForWidth(size.width)
        parameters.forceSpoiler = spoiler
        let view = ChatLayoutUtils.contentNode(for: media).init(frame: NSRect(origin: .zero, size: size))
        view.update(with: media, size: size, context: context, parent: nil, parameters: parameters, animated: false)
        return view
    }

    public static func makeSliderView(mediaIDs: [String], width: CGFloat, media: @escaping (String) -> Media?, context: any AccountContextProtocol, spoilers: [Bool] = [], view existingView: InstantPageV2SlideshowView? = nil) -> NSView? {
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.LocalWebpage, id: 0), content: .Pending(0, nil))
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
        let size = NSMakeSize(width, height)
        let view = existingView ?? InstantPageV2SlideshowView(frame: CGRect(origin: .zero, size: size))
        let previousIndex = view.currentMediaIndex
        let previousMedia = view.currentMedia
        view.setFrameSize(size)
        view.cornerRadius = 0
        view.configure(medias: medias, context: context, config: { media, _, index, _ in
            let parent = Message(media, stableId: UInt32(truncatingIfNeeded: arc4random()),
                                 messageId: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Local, id: 0))
            let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: theme)
            let parameters = ChatMediaGalleryParameters(showMedia: { _ in }, showMessage: { _ in }, isWebpage: true,
                                                        presentation: presentation, media: media, automaticDownload: true)
            parameters.forceSpoiler = spoilers.indices.contains(index) && spoilers[index]
            return (parent, parameters)
        }, size: size)
        if let previousIndex {
            let index = previousMedia.flatMap { previous in
                (medias.first(where: { $0.index == previousIndex && $0.media.isEqual(to: previous) })
                    ?? medias.first(where: { $0.media.isEqual(to: previous) }))?.index
            } ?? medias.last(where: { $0.index <= previousIndex })?.index ?? medias[0].index
            view.selectMedia(at: index)
        }
        return view
    }

    static func presentEditorContextMenu(_ editor: RichTextEditorView, media: EditorMediaContext?, hasSelection: Bool, event: NSEvent, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        func icon(_ r: TelegramThemeImage) -> (NSColor, ContextMenuItem) -> AppMenuItemImageDrawable { menuIcon(r) }
        var items: [ContextMenuItem] = []
        if hasSelection {
            items.append(ContextMenuItem(L.richTextEditor.cut, handler: { editor.makeEditorFirstResponder(); editor.cut() }, itemImage: icon(.menuCut)))
            items.append(ContextMenuItem(L.richTextEditor.copy, handler: { editor.makeEditorFirstResponder(); editor.copySelection() }, itemImage: icon(.menuCopy)))
        }
        items.append(ContextMenuItem(L.richTextEditor.paste, handler: { editor.makeEditorFirstResponder(); editor.paste() }, itemImage: icon(.menuPaste)))
        items.append(ContextMenuItem(L.richTextEditor.selectAll, handler: { editor.makeEditorFirstResponder(); editor.selectAll() }, itemImage: icon(.menuSelectAll)))

        if media == nil {
            let formatItem = ContextMenuItem(L.richTextEditor.format, itemImage: icon(.menuText))
            let formatMenu = ContextMenu(presentation: .current(presentation.colors))
            formatMenu.addItem(ContextMenuItem(L.textView.transformBold, handler: { editor.makeEditorFirstResponder(); editor.toggleBold() }, itemImage: icon(.menuBold)))
            formatMenu.addItem(ContextMenuItem(L.textView.transformItalic, handler: { editor.makeEditorFirstResponder(); editor.toggleItalic() }, itemImage: icon(.menuItalic)))
            formatMenu.addItem(ContextMenuItem(L.textView.transformUnderline, handler: { editor.makeEditorFirstResponder(); editor.toggleUnderline() }, itemImage: icon(.menuUnderline)))
            formatMenu.addItem(ContextMenuItem(L.textView.transformStrikethrough, handler: { editor.makeEditorFirstResponder(); editor.toggleStrikethrough() }, itemImage: icon(.menuStrikethrough)))
            formatMenu.addItem(ContextMenuItem(L.richTextEditor.link, handler: { presentLinkPrompt(editor, context: context) }, itemImage: icon(.menuLink)))
            formatMenu.addItem(ContextMenuItem(L.textView.transformSpoiler, handler: { editor.makeEditorFirstResponder(); editor.toggleSpoiler() }, itemImage: icon(.menuSpoiler)))
            formatMenu.addItem(ContextMenuItem(L.richTextEditor.body, handler: { editor.makeEditorFirstResponder(); editor.setParagraphStyle(.body) }, itemImage: icon(.menuText)))
            formatItem.submenu = formatMenu
            items.append(formatItem)
        }

        if editor.currentFormula() != nil {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(L.richTextEditor.editFormula, handler: { presentLatexPrompt(editor, context: context) },
                                         itemImage: icon(.iconRichEditorLatex)))
        }

        if editor.isCaretInCodeBlock {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(L.richTextEditorWindow.setLanguage, handler: {
                presentCodeLanguagePrompt(editor, context: context)
            }, itemImage: MenuAnimation.menu_edit.value))
        }

        if let media {
            items.append(ContextSeparatorItem())
            if media.kind == "collage" || media.kind == "slideshow" {
                items.append(ContextMenuItem(L.richTextEditor.addMedia, handler: {
                    presentAddToGroupPicker(editor, context: context, cache: cache, disposable: disposable,
                                            groupID: media.blockID, convertBlockID: nil, analyticsContext: analyticsContext)
                }, itemImage: MenuAnimation.menu_shared_media.value))
                let toSlider = media.kind == "collage"
                items.append(ContextMenuItem(toSlider ? L.richTextEditor.showAsSlider : L.richTextEditor.showAsCollage, handler: {
                    editor.setMediaGroupKind(groupID: media.blockID, kind: toSlider ? "slideshow" : "collage")
                }))
            } else if media.kind == "image" || media.kind == "video" {
                items.append(ContextMenuItem(L.richTextEditor.addMedia, handler: {
                    presentAddToGroupPicker(editor, context: context, cache: cache, disposable: disposable,
                                            groupID: nil, convertBlockID: media.blockID, analyticsContext: analyticsContext)
                }, itemImage: MenuAnimation.menu_shared_media.value))
            }
            items.append(ContextMenuItem(L.richTextEditor.remove, handler: { editor.removeMediaBlock(blockID: media.blockID) },
                                         itemMode: .destruct, itemImage: icon(.menuDeleteCell)))
        } else if editor.isCaretInTable {
            func tItem(_ title: String, _ glyph: TelegramThemeImage, mode: AppMenu.ItemMode = .normal, _ apply: @escaping () -> Void) -> ContextMenuItem {
                ContextMenuItem(title, handler: { editor.makeEditorFirstResponder(); apply() }, itemMode: mode, itemImage: icon(glyph))
            }
            let hl = cellHighlightColor
            items.append(ContextSeparatorItem())
            items.append(tItem(L.richTextEditor.insertAbove, .menuAddAbove) { editor.insertTableRowAbove() })
            items.append(tItem(L.richTextEditor.insertBelow, .menuAddBelow) { editor.insertTableRowBelow() })
            items.append(tItem(L.richTextEditor.insertLeft, .menuAddLeft) { editor.insertTableColumnLeft() })
            items.append(tItem(L.richTextEditor.insertRight, .menuAddRight) { editor.insertTableColumnRight() })
            items.append(ContextSeparatorItem())
            items.append(tItem(L.richTextEditor.highlight, .menuHighlight) { editor.setTableCellHighlight(hl) })
            items.append(tItem(L.richTextEditor.removeHighlight, .menuRemoveHighlight) { editor.removeTableCellHighlight() })
            items.append(ContextSeparatorItem())
            items.append(tItem(L.richTextEditor.alignLeft, .menuAlignLeft) { editor.setTableColumnAlignment(.left) })
            items.append(tItem(L.richTextEditor.alignCenter, .menuCenterHorizontal) { editor.setTableColumnAlignment(.center) })
            items.append(tItem(L.richTextEditor.alignRight, .menuAlignRight) { editor.setTableColumnAlignment(.right) })
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(editor.isCaretTableBordered ? L.richTextEditor.tableBordersOff : L.richTextEditor.tableBordersOn,
                                         handler: { editor.makeEditorFirstResponder(); editor.toggleTableBordered() }))
            items.append(ContextMenuItem(editor.isCaretTableCompact ? L.richTextEditor.tableCompactOff : L.richTextEditor.tableCompactOn,
                                         handler: { editor.makeEditorFirstResponder(); editor.toggleTableCompact() }))
            items.append(ContextSeparatorItem())
            items.append(tItem(L.richTextEditor.deleteRow, .menuDeleteCell, mode: .destruct) { editor.deleteTableRow() })
            items.append(tItem(L.richTextEditor.deleteColumn, .menuDeleteCell, mode: .destruct) { editor.deleteTableColumn() })
        } else if editor.canInsertInlineButton {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(L.richTextEditor.menuInlineButton, handler: {
                presentNewButtonSheet(editor, isBlockPill: false, context: context)
            }, itemImage: icon(.menuAddButton)))
        }
        ContextMenu.show(items: items, view: editor, event: event)
    }

    static func presentAddToGroupPicker(_ editor: RichTextEditorView, context: any AccountContextProtocol, cache: MediaFileCache, disposable: MetaDisposable, groupID: String?, convertBlockID: String?, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let targetBlockID = groupID ?? convertBlockID
        let targetTileIndex: Int? = groupID == nil ? nil : 0
        guard let window = editor.window, let targetBlockID,
              let originalMediaID = editor.mediaID(forBlock: targetBlockID, tileIndex: targetTileIndex) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: origin)
        let sheetPresentation = origin.beginPresentation()
        panel.beginSheetModal(for: window) { [editor, panel] response in
            defer { sheetPresentation.end() }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
            guard response == .OK else { return }
            let urls = Array(panel.urls.prefix(10))
            guard !urls.isEmpty else { return }
            let signals = urls.map { Sender.generateMedia(for: MediaSenderContainer(path: $0.path, isFile: false),
                                                          account: context.account, isSecretRelated: false) }
            disposable.set(current.preservingPresentation(combineLatest(signals) |> deliverOnMainQueue).start(next: { [weak editor] results in
                guard let editor,
                      editor.mediaID(forBlock: targetBlockID, tileIndex: targetTileIndex) == originalMediaID else { return }
                var mediaIDs: [String] = []
                for (media, _) in results { let id = "media-\(arc4random())"; cache.media[id] = media; mediaIDs.append(id) }
                editor.makeEditorFirstResponder()
                if let groupID {
                    editor.addMediaToGroup(groupID: groupID, mediaIDs: mediaIDs)
                } else if let convertBlockID {
                    editor.convertMediaToGroup(blockID: convertBlockID, kind: "collage", addingMediaIDs: mediaIDs)
                }
            }))
        }
    }

    static func presentLinkPrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        guard !editor.hasStructuralTableSelection else { return }
        LoomScreens.open(
            "input.urlformatter",
            context: context,
            state: [
                "text": .string(editor.selectedText()),
                "defaultURL": editor.currentLink().map(Value.string) ?? .null,
                "hosts": .list([]),
            ],
            presentation: .modal,
            onResult: { [weak editor] result in
                guard let editor, case let .record(fields) = result, let text = fields["text"]?.asString else { return }
                editor.makeEditorFirstResponder()
                editor.applyLink(text: text, url: fields["url"]?.asString)
            }
        )
    }

    static func presentLatexPrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        guard !editor.hasStructuralTableSelection else { return }
        guard let base = InputDataUIHooks.shared.loomEnvironment(theme),
              let controller = LoomScreens.modal(
                  "chat.rich_editor.formula",
                  environment: base,
                  state: ["latex": .string(editor.currentFormula() ?? "")],
                  onResult: { [weak editor] result in
                      guard let editor, let latex = result.asString else { return }
                      editor.makeEditorFirstResponder()
                      editor.insertFormula(latex: latex)
                  }
              ) else { return }
        showModal(with: controller, for: context.window)
    }

    static func presentCodeLanguagePrompt(_ editor: RichTextEditorView, context: any AccountContextProtocol) {
        LoomScreens.open(
            "chat.rich_editor.code_language",
            context: context,
            state: ["language": .string(editor.caretCodeBlockLanguage ?? "")],
            presentation: .modal,
            onResult: { [weak editor] result in
                editor?.setCodeBlockLanguage(result.asString)
                editor?.makeEditorFirstResponder()
            }
        )
    }

    static func validatedButtonURL(_ raw: String) -> String? {
        var candidates: [String] = [raw]
        let normalized = caseNormalizedURL(raw)
        if normalized != raw {
            candidates.append(normalized)
        }
        for candidate in candidates {
            let attr = NSMutableAttributedString(string: candidate)
            LinkHooks.shared.detectLinks(attr, [.Links])
            var detected: String? = nil
            attr.enumerateAttribute(NSAttributedString.Key.link, in: attr.range, options: NSAttributedString.EnumerationOptions(rawValue: 0), using: { value, range, stop in
                guard let value = ChatInputUIHooks.shared.resolveInAppLink(value), range.length == attr.length else { return }
                switch value {
                case let .external(link, _):
                    detected = link
                default:
                    detected = candidate
                }
                let s: ObjCBool = true
                stop.pointee = s
            })
            if let detected {
                return detected
            }
        }
        return nil
    }

    public static func presentNewButtonSheet(_ editor: RichTextEditorView, isBlockPill: Bool, context: any AccountContextProtocol) {
        let seed: ButtonRef
        if isBlockPill {
            seed = ButtonRef(label: [], action: .url(""))
        } else {
            let label = editor.selectedText()
            seed = ButtonRef(label: label.isEmpty ? [] : [TextRun(text: label)], action: .url(""))
        }
        presentButtonEditor(editor, button: seed, isBlockPill: isBlockPill, showsDelete: false,
                            context: context) { [weak editor] updated in
            guard let editor, let updated else { return }
            editor.makeEditorFirstResponder()
            if isBlockPill {
                editor.insertButtonRow(with: updated)
            } else {
                editor.insertInlineButton(with: updated)
            }
        }
    }

    static func presentButtonEditor(_ editor: RichTextEditorView, button: ButtonRef, isBlockPill: Bool,
                                    showsDelete: Bool = true,
                                    context: any AccountContextProtocol, completion: @escaping (ButtonRef?) -> Void) {
        guard let controller = RichTextButtonEditorModalController(context: context, button: button, isBlockPill: isBlockPill, showsDelete: showsDelete, completion: { [weak editor] updated in
            completion(updated)
            if updated != nil {
                editor?.makeEditorFirstResponder()
            }
        }) else { return }
        showModal(with: controller, for: context.window)
    }

    static func presentMediaTileMenu(_ editor: RichTextEditorView, context ctx: MediaControlsContext,
                                     tileIndex: Int, event: NSEvent?, accountContext context: any AccountContextProtocol,
                                     cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let isGroup = (ctx.kind == .collage || ctx.kind == .slider)
        guard let tileIndex = editor.mediaTileIndex(forBlock: ctx.blockID, controlIndex: tileIndex) else { return }
        let tileArg: Int? = isGroup ? tileIndex : nil
        guard let mediaID = editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) else { return }
        let isImage = cache.media[mediaID] is TelegramMediaImage
        let isVideo = (cache.media[mediaID] as? TelegramMediaFile)?.isVideo == true
        var items: [ContextMenuItem] = []
        if isImage {
            let mid = mediaID
            items.append(ContextMenuItem(L.richTextEditor.edit, handler: {
                presentMediaEditor(editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, mediaID: mid,
                                   accountContext: context, cache: cache, disposable: disposable, analyticsContext: analyticsContext)
            }, itemImage: MenuAnimation.menu_change_colors.value))
        }
        if isImage || isVideo {
            let on = editor.isMediaSpoiler(blockID: ctx.blockID, tileIndex: tileArg)
            items.append(ContextMenuItem(on ? L.previewSender.spoilerTooltipDisable : L.previewSender.spoilerTooltipEnable, handler: {
                guard editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) == mediaID else { return }
                editor.makeEditorFirstResponder()
                editor.setMediaSpoiler(blockID: ctx.blockID, tileIndex: tileArg, spoiler: !on)
            }, state: on ? .on : nil, itemImage: (on ? MenuAnimation.menu_eye : MenuAnimation.menu_eye_slash).value))
        }
        items.append(ContextMenuItem(L.richTextEditor.replace, handler: {
            presentReplacePicker(editor, ctx: ctx, tileIndex: tileIndex, isGroup: isGroup, originalMediaID: mediaID,
                                 accountContext: context, cache: cache, disposable: disposable, analyticsContext: analyticsContext)
        }, itemImage: MenuAnimation.menu_shared_media.value))
        items.append(ContextMenuItem(L.richTextEditor.delete, handler: {
            guard editor.mediaID(forBlock: ctx.blockID, tileIndex: tileArg) == mediaID else { return }
            if isGroup { editor.makeEditorFirstResponder(); editor.removeCollageTile(groupID: ctx.blockID, index: tileIndex) }
            else { editor.removeMediaBlock(blockID: ctx.blockID) }
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        if let event = event ?? Control.currentInteractionEvent {
            ContextMenu.show(items: items, view: editor, event: event)
        }
    }

    private static func presentReplacePicker(_ editor: RichTextEditorView, ctx: MediaControlsContext,
                                             tileIndex: Int, isGroup: Bool, originalMediaID: String, accountContext context: any AccountContextProtocol,
                                             cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let window = editor.window,
              editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == originalMediaID else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        Analytics.shared.screens.showStandalone(.systemFilePicker, owner: panel, context: origin)
        let sheetPresentation = origin.beginPresentation()
        panel.beginSheetModal(for: window) { [editor, panel] resp in
            defer { sheetPresentation.end() }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            Analytics.shared.screens.hideStandalone(owner: panel)
            guard resp == .OK, let url = panel.url,
                  editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == originalMediaID else { return }
            disposable.set(current.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: url.path, isFile: false),
                                                                               account: context.account, isSecretRelated: false)
                                                          |> deliverOnMainQueue).start(next: { [weak editor] media, _ in
                guard let editor,
                      editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == originalMediaID else { return }
                let newID = "media-\(arc4random())"; cache.media[newID] = media
                editor.makeEditorFirstResponder()
                if isGroup { editor.replaceGroupMedia(groupID: ctx.blockID, index: tileIndex, newMediaID: newID) }
                else { editor.replaceMedia(blockID: ctx.blockID, newMediaID: newID) }
            }))
        }
    }

    private static func presentMediaEditor(_ editor: RichTextEditorView, ctx: MediaControlsContext,
                                           tileIndex: Int, isGroup: Bool, mediaID: String,
                                           accountContext context: any AccountContextProtocol,
                                           cache: MediaFileCache, disposable: MetaDisposable, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        guard editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID,
              let image = cache.media[mediaID] as? TelegramMediaImage,
              let resource = image.representationForDisplayAtSize(PixelDimensions(1280, 1280))?.resource else { return }
        let operation = DisposableSet()
        disposable.set(operation)
        operation.add(origin.preservingPresentation(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .image, reference: .standalone(resource: resource))).start())
        let editedMedia = context.account.postbox.mediaBox.resourceData(resource)
            |> filter { $0.complete }
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { [weak editor] data -> Signal<Media, NoError> in
                let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                let analyticsPresentation = current.beginPresentation()
                defer { analyticsPresentation.end() }
                guard let editor,
                      editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID,
                      let path = MediaBoxContent.temporaryCopy(path: data.storagePath, fileName: "image.\(kMediaImageExt)") else { return .complete() }
                let url = URL(fileURLWithPath: path)
                let editResult = ChatNavigationHooks.shared.editImageObserved(context, url, nil, analyticsContext: current)
                return current.preservingPresentation(editResult |> take(1) |> deliverOnMainQueue
                    |> mapToSignal { [weak editor] new, _ -> Signal<Media, NoError> in
                        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                        let analyticsPresentation = current.beginPresentation()
                        defer { analyticsPresentation.end() }
                        guard let editor, new != url,
                              editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID else { return .complete() }
                        return current.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: new.path, isFile: false), account: context.account, isSecretRelated: false)
                            |> map { $0.0 })
                    })
            }
            |> deliverOnMainQueue
        operation.add(origin.preservingPresentation(editedMedia).start(next: { [weak editor] media in
            guard let editor,
                  editor.mediaID(forBlock: ctx.blockID, tileIndex: isGroup ? tileIndex : nil) == mediaID else { return }
            let newID = "media-\(arc4random())"
            cache.media[newID] = media
            editor.makeEditorFirstResponder()
            if isGroup { editor.replaceGroupMedia(groupID: ctx.blockID, index: tileIndex, newMediaID: newID) }
            else { editor.replaceMedia(blockID: ctx.blockID, newMediaID: newID) }
        }))
    }
}

@available(macOS 12, *)
public final class RichEditorSpoilerEffect: SpoilerEffect {
    private let dust = InvisibleInkDustView()
    public init() {}
    public var nsView: NSView { dust }
    public var isRevealed: Bool { dust.isRevealed }
    public func update(size: CGSize, color: NSColor, lineRects: [CGRect], wordRects: [CGRect]) {
        dust.update(size: size, color: color, textColor: color, rects: lineRects, wordRects: wordRects)
    }
    public func dissolve(explodingAt point: CGPoint?, completion: @escaping () -> Void) {
        dust.update(revealed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { completion() }
    }
}

@available(macOS 12, *)
public func richTextBlocksFromInAppPasteboard() -> [Block]? {
    guard let data = NSPasteboard.general.data(forType: .kInApp) else { return nil }
    let decoder = AdaptedPostboxDecoder()
    guard let state = try? decoder.decode(ChatTextInputState.self, from: data), !state.inputText.isEmpty else { return nil }
    return richTextDocument(text: state.inputText, entities: state.messageTextEntities()).blocks
}

@available(macOS 12, *)
final class EmojiFileCache {
    var files: [String: TelegramMediaFile] = [:]
}

@available(macOS 12, *)
final class MediaFileCache {
    var media: [String: Media] = [:]
}

private final class RichTextMenuIcon: NSView, AppMenuItemImageDrawable {
    private let icon: NSImage
    private let imageView = ImageView()

    init(_ icon: NSImage) {
        self.icon = icon
        super.init(frame: NSMakeRect(0, 0, 18, 18))
        imageView.isAccessibilityDecorative = true
        addSubview(imageView)
        imageView.frame = bounds
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func updateState(_ controlState: ControlState) {}

    func setColor(_ color: NSColor) { imageView.image = icon.precomposed(color) }

    func isEqual(to other: ContextMenuItem) -> Bool { false }
}

private final class RichTextEditorImageContentView: ChatInteractiveContentView {
    private var appliedImageSize: NSSize?

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        if media != nil, size.width > 0, size.height > 0, appliedImageSize != size {
            appliedImageSize = size
            update(size: size)
        }
    }
}
