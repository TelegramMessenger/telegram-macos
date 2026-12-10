import Cocoa
import AppAnalytics
import TelegramCore
import Postbox
import TGUIKit
import SwiftSignalKit
import QuartzCore
import CoreMedia
import InAppSettings
import RichTextEditorCore
import RichTextEditorViews
import TelegramMediaResources
import InstantPageRendering
import TelegramTheme
import InlineStickerLayer
import InputView
import InlineStickers

private final class RichDraftDocumentView: Control {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }
    override func scrollWheel(with event: NSEvent) {
        enclosingScrollView?.scrollWheel(with: event)
    }
}

public final class RichTextDraftPreviewView: View {
    public static let maxPreviewHeight: CGFloat = 180
    /// The height cap before the content scrolls — the host sets this to the plain text view's max height so
    /// a rich draft grows to the same extent as normal typed text. Defaults to the standalone `maxPreviewHeight`.
    public var maxContentHeight: CGFloat = RichTextDraftPreviewView.maxPreviewHeight
    /// Top/bottom inset between the content and the preview edges (applied via the scroll view).
    public static let vInset: CGFloat = 6

    private let scrollView = NSScrollView()
    /// The scroll document — clickable (reopens the editor) and sized to the FULL content height.
    private let documentControl = RichDraftDocumentView()
    private let pageView = InstantPageV2View(frame: .zero)
    private var page: InstantPage?
    private var presentationTheme: TelegramPresentationTheme = theme
    private weak var chatInteraction: ChatInteraction?

    /// Editable text-only mode: when the draft carries no media we host a live `RichTextEditorView`
    /// (no toolbar; Return sends; new paragraphs forbidden) so the text can be edited in place. Stored as
    /// `NSView?` so the property isn't macOS-12-gated; reached via `richEditor`.
    private var editorView: NSView?
    private var isEditable = false
    /// Media backing the inline editor's blocks (synthetic `mediaID` → `Media`), so the host can compose +
    /// send the edited content with its media intact.
    private var mediaCache: [String: Media] = [:]
    /// Fired when Return is pressed inside the inline editor (the host sends the current content).
    public var onSend: (() -> Void)?
    /// Fired when the inline editor's content height changes (the host re-measures the row).
    public var onEditorHeightChange: (() -> Void)?
    public var onEditorContentChange: (() -> Void)?

    @available(macOS 12, *)
    private var richEditor: RichTextEditorView? { editorView as? RichTextEditorView }

    /// The inline editor's current content (media-preserving), or nil when not in editable mode. The host
    /// composes + sends this.
    public func currentOutgoing() -> [RichTextOutgoingBlock]? {
        if #available(macOS 12, *) { return richEditor?.outgoingBlocks() }
        return nil
    }

    /// The focusable inline editor view (only in editable mode), so the composer can route first-responder to
    /// it instead of the hidden plain-text field — making the draft text editable in place.
    public var editorResponder: NSView? { isEditable ? editorView : nil }

    /// The media backing the inline editor's current content — so the host resolves `mediaID`s when it
    /// composes + sends.
    public func currentMedia() -> [String: Media] { mediaCache }

    /// True while the live inline editor is shown (vs the read-only preview).
    public var isInlineEditing: Bool { isEditable }
    private var reseedsEditor = false
    public func reseedEditorOnNextUpdate() {
        reseedsEditor = true
    }

    /// Undo / redo on the inline editor (host wires ⌘Z / ⌘⇧Z to these).
    public func undoInline() { if #available(macOS 12, *) { richEditor?.undo() } }
    public func redoInline() { if #available(macOS 12, *) { richEditor?.redo() } }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .allowed
        // Top/bottom breathing room that survives scrolling (the content never sits flush against the
        // preview's edges).
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: RichTextDraftPreviewView.vInset, left: 0, bottom: RichTextDraftPreviewView.vInset, right: 0)
        scrollView.documentView = documentControl
        documentControl.addSubview(pageView)
        pageView.userInteractionEnabled = false
        // Clicking the rich text never opens the modal editor — only the expand icon does. (A text-only draft
        // is the live inline editor and edits on click; a media draft's read-only preview is inert.)
        addSubview(scrollView)
        layer?.masksToBounds = true
    }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
    }

    /// Re-lays the stored draft at a new width (used by the host on resize). Returns the capped height.
    @discardableResult
    public func relayout(width: CGFloat) -> CGFloat {
        // In editable mode just re-measure the live editor (re-seeding would reset the caret); the read-only
        // preview re-lays its stored page.
        if #available(macOS 12, *), isEditable {
            return measureEditable(width: width)
        }
        guard let page = self.page else { return 0 }
        return update(instantPage: page, width: width, chatInteraction: chatInteraction, theme: presentationTheme)
    }

    // MARK: - Editable text-only mode

    /// Hosts (or refreshes) the live inline editor, seeded from the text-only draft. Re-seeds on each call
    /// (an external draft change); per-keystroke growth goes through `relayout` → `measureEditable` instead,
    /// so the caret isn't reset while typing.
    @available(macOS 12, *)
    private func updateEditable(instantPage: InstantPage, width: CGFloat) -> CGFloat {
        isEditable = true
        scrollView.isHidden = true
        let isNew = richEditor == nil
        let editor: RichTextEditorView
        if let existing = richEditor {
            editor = existing
        } else {
            editor = RichTextEditorView(frame: .zero)
            editor.isScrollEnabled = true
            editor.showsScroller = false
            editor.showsTableControls = false
            editor.pasteFragmentProvider = { ChatHistoryUIHooks.shared.richTextHooks.blocksFromInAppPasteboard() }
            editor.withPasteContext = { [weak self] paste in
                let presentation = Analytics.shared.unresolvedContext().beginPresentation()
                defer { presentation.end() }
                self?.chatInteraction?.excludeRichTextDraftAnalytics()
                paste()
            }
            // Return follows the plain-input send preference: the configured send combo (Enter, or ⌘/⇧-Enter)
            // sends; any other Return combo falls through (returns false) so the editor inserts a newline.
            editor.onReturnKey = { [weak self] in
                guard let self = self, let event = Control.currentInteractionEvent, FastSettings.checkSendingAbility(for: event) else { return false }
                self.onSend?()
                return true
            }
            editor.onContentHeightChange = { [weak self] in self?.onEditorHeightChange?() }
            editor.onFormatStateChange = { [weak self] in self?.onEditorContentChange?() }
            // Render custom-emoji atoms as the app's animated inline stickers (same provider as the modal
            // editor) — without this an inline draft's custom emoji draw as blanks.
            if let context = self.chatInteraction?.interactionContext {
                editor.registerEmojiViewProvider { id, size in
                    guard let fileId = Int64(id) else { return nil }
                    let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: "")
                    return InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             emoji: emoji, size: size)
                }
            }
            // Same libprisma highlighter the modal editor registers — without it a code block in the
            // inline draft renders plain while the identical document highlights in the modal and in the
            // sent bubble.
            ChatHistoryUIHooks.shared.richTextHooks.installSyntaxHighlighter(editor, { [weak self] in
                self?.presentationTheme ?? theme
            })
            // Host media blocks (map / file / audio / video) and media groups (collage / slider) with the
            // same chat content nodes the modal editor uses, backed by the draft's media cache — so a
            // media-bearing draft edits in place (its caption is a normal editable region).
            if let interaction = self.chatInteraction {
                let context = interaction.interactionContext
                editor.registerMediaBlockViewProvider { [weak self] _, mediaID, spoiler, width in
                    guard let media = self?.mediaCache[mediaID] else { return nil }
                    return ChatHistoryUIHooks.shared.richTextHooks.makeMediaContentView(media, width, spoiler,
                                                                          context, interaction)
                }
                editor.registerMediaBlockViewTeardown { view in
                    guard let content = view as? ChatMediaContentView else { return }
                    content.willRemove()
                    content.clean()
                }
                editor.registerMediaGroupMosaic { [weak self] mediaIDs, maxWidth in
                    var messages: [Message] = []
                    for (i, mid) in mediaIDs.enumerated() {
                        guard let media = self?.mediaCache[mid] else { continue }
                        messages.append(Message(media, stableId: UInt32(truncatingIfNeeded: i + 1),
                                                messageId: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Local, id: Int32(i))))
                    }
                    guard messages.count == mediaIDs.count, !messages.isEmpty else { return [] }
                    let grouped = GroupedLayout(messages, type: .photoOrVideo)
                    grouped.measure(NSMakeSize(maxWidth, min(maxWidth, 320.0)), spacing: 2.0)
                    return (0 ..< grouped.count).map { grouped.frame(at: $0) }
                }
                editor.registerMediaGroupTileProvider { [weak self] mediaID, spoiler, size in
                    guard let media = self?.mediaCache[mediaID] else { return nil }
                    return ChatHistoryUIHooks.shared.richTextHooks.makeCollageTileView(media, size, spoiler,
                                                                         context, interaction)
                }
                editor.registerMediaGroupSliderProvider { [weak self] mediaIDs, width in
                    ChatHistoryUIHooks.shared.richTextHooks.makeSliderView(mediaIDs, width,
                                                             { self?.mediaCache[$0] }, context)
                }
            }
            addSubview(editor)
            editor.spoilerEffectProvider = { _ in ChatHistoryUIHooks.shared.richTextHooks.makeSpoilerEffect() }
            self.editorView = editor
        }
        // Inline in the composer we want the text to sit close to the left edge (like the plain input), not
        // behind a wide document margin — so drop the editor's horizontal content margin.
        editor.contentMargin = 0
        // Match the modal editor's appearance so selections (incl. the image-selection wash) are a translucent
        // accent tint over the content, not an opaque fill.
        let colors = presentationTheme.colors
        // Button pill slots mirror `buildInstantPageTheme`'s non-bubbled incoming derivation, so the
        // editor's pills match the rendered message: inline neutral = (panelBackground, panelAccent),
        // block neutral = (tableHeader, panelPrimary), primary = (checkboxFill, checkboxForeground).
        editor.editorAppearance = EditorAppearance(
            caretColor: colors.text,
            selectionFocused: colors.accent.withAlphaComponent(0.7),
            selectionUnfocused: colors.accent.withAlphaComponent(0.5),
            background: .clear,
            linkColor: colors.link,
            inlineCodeBackground: colors.grayBackground,
            defaultForeground: colors.text,
            secondaryForeground: colors.grayText,
            spoilerCoverColor: colors.grayText,
            codeAccent: colors.accent,
            isDark: colors.isDark,
            buttonNeutralFill: colors.accent.withAlphaComponent(0.1),
            buttonNeutralLabel: colors.accent,
            buttonNeutralBlockFill: colors.isDark ? colors.accent.withAlphaComponent(0.1) : NSColor(rgb: 0x000000, alpha: 0.05),
            buttonNeutralBlockLabel: colors.text,
            buttonPrimaryFill: colors.accent,
            buttonPrimaryLabel: colors.underSelectedColor,
            buttonDanger: colors.redUI,
            buttonSuccess: colors.isDark ? NSColor(rgb: 0x30cf30) : NSColor(rgb: 0x26972c)
        )
        editor.isHidden = false
        let hInset: CGFloat = 4
        let avail = max(40, width - hInset * 2)
        editor.frame = NSMakeRect(hInset, RichTextDraftPreviewView.vInset, avail, max(1, editor.frame.height))
        // Seed only when creating the editor or when the change is EXTERNAL (editor not focused). While the
        // user is actively editing, the editor is the live source of truth — re-seeding (e.g. from our own
        // draft-sync round-trip) would reset the caret.
        let focused = (window?.firstResponder as? NSView).map { $0 === editor || $0.isDescendant(of: editor) } ?? false
        if isNew || !focused || reseedsEditor {
            let clearsUndo = reseedsEditor
            reseedsEditor = false
            let (blocks, media) = richTextOutgoing(from: instantPage)
            self.mediaCache = media
            editor.setOutgoingBlocks(blocks)
            if clearsUndo {
                editor.removeAllUndoActions()
            }
            editor.moveCaretToEnd()
        }
        return measureEditable(width: width)
    }

    @available(macOS 12, *)
    private func measureEditable(width: CGFloat) -> CGFloat {
        guard let editor = richEditor else { return 0 }
        let hInset: CGFloat = 4
        let vInset = RichTextDraftPreviewView.vInset
        let avail = max(40, width - hInset * 2)
        let full = editor.contentHeight
        let visible = min(full, maxContentHeight - vInset * 2)
        editor.frame = NSMakeRect(hInset, vInset, avail, max(1, visible))
        return min(full + vInset * 2, maxContentHeight)
    }

    /// Supplies `InstantPageV2View` what it needs to render embedded media (photo/video/file/map/audio):
    /// a synthetic local parent `Message` carrying the media + the matching layout parameters. Without it,
    /// media falls back to grey placeholders.
    private func makeMediaConfig(_ chatInteraction: ChatInteraction, _ presentationTheme: TelegramPresentationTheme) -> (Media, CGSize, Int, Bool) -> (parent: Message, parameters: ChatMediaLayoutParameters)? {
        return { [weak chatInteraction] media, size, _, isFile in
            guard let interaction = chatInteraction else { return nil }
            let context = interaction.interactionContext
            let parent = Message(stableId: 0, stableVersion: 0,
                                 id: MessageId(peerId: interaction.peerId, namespace: Namespaces.Message.Local, id: 0),
                                 globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil,
                                 timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [],
                                 forwardInfo: nil, author: nil, text: "", attributes: [], media: [media],
                                 peers: SimpleDictionary(), associatedMessages: SimpleDictionary(),
                                 associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let presentation = ChatMediaPresentation.make(for: parent, account: context.account, renderType: .bubble, theme: presentationTheme)
            if let map = media as? TelegramMediaMap {
                let scale: CGFloat = 2.0
                var pw = max(1, Int((size.width > 0 ? size.width : 320) * scale))
                var ph = max(1, Int((size.height > 0 ? size.height : 120) * scale))
                let maxW = 1280
                if pw > maxW {
                    ph = Int(CGFloat(ph) * CGFloat(maxW) / CGFloat(pw))
                    pw = maxW
                }
                let resource = MapSnapshotMediaResource(latitude: map.latitude, longitude: map.longitude, width: Int32(pw), height: Int32(ph), zoom: 15)
                let parameters = ChatMediaMapLayoutParameters(map: map, resource: resource, presentation: presentation, automaticDownload: true, execute: {}, imageSize: size.width > 0 && size.height > 0 ? size : nil, cornerRadius: 8)
                return (parent, parameters)
            }
            if isFile, let file = media as? TelegramMediaFile {
                let parameters = ChatMediaLayoutParameters.layout(
                    for: file,
                    isWebpage: true,
                    chatInteraction: interaction,
                    presentation: presentation,
                    automaticDownload: true,
                    isIncoming: false,
                    isFile: true,
                    autoplayMedia: AutoplayMediaPreferences.defaultSettings,
                    isChatRelated: true
                )
                return (parent, parameters)
            }
            if let file = media as? TelegramMediaFile, file.isMusic || file.isVoice {
                let parameters = ChatMediaLayoutParameters.layout(for: file, isWebpage: true, chatInteraction: interaction, presentation: presentation, automaticDownload: true, isIncoming: false, autoplayMedia: AutoplayMediaPreferences.defaultSettings, isChatRelated: true)
                return (parent, parameters)
            }
            // Photo / video / generic file → the standard gallery parameters; tapping is a no-op here
            // (the whole preview reopens the editor on click).
            let parameters = ChatMediaGalleryParameters(showMedia: { _ in }, showMessage: { _ in }, isWebpage: true, media: media, automaticDownload: true)
            return (parent, parameters)
        }
    }

    /// Lays the draft out at `width` and returns the (capped) height the host should reserve.
    @discardableResult
    public func update(instantPage: InstantPage, width: CGFloat, chatInteraction: ChatInteraction?, theme presentationTheme: TelegramPresentationTheme) -> CGFloat {
        self.page = instantPage
        self.presentationTheme = presentationTheme
        self.chatInteraction = chatInteraction
        // Every draft edits in the live inline editor: media blocks (map / video / file-audio) and media
        // groups (collage / slider) are hosted with the same chat content nodes as the modal editor, so
        // their captions are ordinary editable regions.
        if #available(macOS 12, *) {
            return updateEditable(instantPage: instantPage, width: width)
        }
        isEditable = false
        editorView?.isHidden = true
        scrollView.isHidden = false
        pageView.context = chatInteraction?.interactionContext
        pageView.mediaContentConfig = chatInteraction.map { self.makeMediaConfig($0, presentationTheme) }
        let webpage = TelegramMediaWebpage(
            webpageId: MediaId(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: "", displayUrl: "", hash: 0, type: nil,
                websiteName: nil, title: nil, text: nil,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                image: nil, file: nil, story: nil, attributes: [],
                instantPage: instantPage
            ))
        )
        let ipTheme = ChatInstantPageTheme.buildInstantPageTheme(for: presentationTheme, isIncoming: true, isBubbled: false)
        // Inset the content so full-width blocks (code, tables, media) don't touch the pill's rounded edges
        // (`hInset` sides), and `pad` keeps the clip edge off the text baseline (descenders aren't shaved).
        let hInset: CGFloat = 8
        let pad: CGFloat = 3
        // Lay out at the content width; if the result overflows the cap (so it scrolls), re-lay reserving the
        // overlay scroller's width on the right so text doesn't run under it.
        func makeLayout(_ w: CGFloat) -> (InstantPageV2Layout, CGFloat) {
            let l = layoutInstantPageV2(webpage: webpage, instantPage: instantPage, boundingWidth: max(40, w), horizontalInset: 0, theme: ipTheme)
            let bottom = l.items.map { $0.frame.maxY }.max() ?? l.contentSize.height
            return (l, bottom + pad * 2)
        }
        let vInset = RichTextDraftPreviewView.vInset
        // Total preview height = document + top/bottom scroll insets; it scrolls once that exceeds the cap.
        func previewHeight(_ docHeight: CGFloat) -> CGFloat { docHeight + vInset * 2 }
        var layoutWidth = width - hInset * 2
        var (layout, docHeight) = makeLayout(layoutWidth)
        if previewHeight(docHeight) > maxContentHeight {
            let scrollerReserve: CGFloat = 14
            layoutWidth = width - hInset - (hInset + scrollerReserve)
            (layout, docHeight) = makeLayout(layoutWidth)
        }
        layoutWidth = max(40, layoutWidth)
        pageView.update(layout: layout, theme: ipTheme)
        // Document holds the FULL content; the scroll view (sized to the capped height by the host, with
        // vertical content insets) scrolls when the document overflows it.
        documentControl.frame = NSMakeRect(0, 0, width, docHeight)
        pageView.frame = NSMakeRect(hInset, pad, layoutWidth, layout.contentSize.height)
        scrollView.frame = bounds
        return min(previewHeight(docHeight), maxContentHeight)
    }
}
