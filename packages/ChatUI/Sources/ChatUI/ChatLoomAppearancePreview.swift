import AppKit
import ChatHistoryModel
import InputDataUI
import LoomCore
import LoomNative
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

public final class ChatLoomAppearancePreview {
    public enum Layout {
        case settings
        case accent
        case wallpaper
        case theme
        case editor
    }

    private var scrollsPreview: Bool { layout == .accent || layout == .theme }
    private var offersSampleMenus: Bool { layout == .accent || layout == .theme || layout == .editor || layout == .wallpaper }

    private static let document = try? LoomScreenSource.bundled(id: "chat.settings.preview", bundle: .module).bundledDocument()

    private let interaction: ChatInteraction
    private let layout: Layout
    private var entries: [ChatHistoryEntry] = []
    private var presentation: TelegramPresentationTheme?
    private var measuredWidth: CGFloat?
    private var measuredRows: [HostedRowItem] = []
    private var revision = 0

    public init(interaction: ChatInteraction, layout: Layout) {
        self.interaction = interaction
        self.layout = layout
    }

    public func update(entries: [ChatHistoryEntry], presentation: TelegramPresentationTheme) {
        self.entries = entries
        self.presentation = presentation
        measuredWidth = nil
        measuredRows = []
        revision += 1
    }

    public func height(width: CGFloat) -> CGFloat {
        rows(width: width).reduce(layout == .wallpaper || layout == .editor ? 0 : 24) { $0 + $1.height }
    }

    public func makeControl() -> LoomNativeControl? {
        guard let document = Self.document else { return nil }
        return Control(preview: self, document: document)
    }

    private func rows(width: CGFloat) -> [HostedRowItem] {
        let inset: CGFloat = layout == .settings ? 28 : 0
        guard width.isFinite, width > inset, let presentation else { return [] }
        if measuredWidth == width { return measuredRows }
        let size = CGSize(width: width, height: 0)
        measuredRows = entries.compactMap { entry in
            if let item = ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: presentation,
                                             channelCommentButton: nil, preview: .message) {
                _ = item.makeSize(width - inset, oldWidth: 0)
                return item
            }
            guard layout == .wallpaper, let action = ChatLoomHistoryServiceItem.action(in: entry),
                  case .customText = action.action else { return nil }
            return ChatCompactMediaItem.prepare { [interaction] in
                ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: presentation)
            }
        }
        measuredWidth = width
        return measuredRows
    }

    private struct EditorViewport {
        let y: CGFloat
        let height: CGFloat

        init?(_ element: Element) {
            var ancestor: Element? = element
            var documentY: CGFloat = 0
            while let node = ancestor, !node.kind.isScroll {
                documentY += node.frame.minY
                ancestor = node.layoutParent
            }
            guard let scroll = ancestor else { return nil }
            y = documentY - scroll.scrollOffset.y
            height = scroll.frame.height
        }
    }

    private final class Control: LoomNativeControl {
        private let preview: ChatLoomAppearancePreview
        private let owner: ChatLoomDrawnRows
        private let loom: LoomView
        private var leases: [NSObject] = []
        private var rows: [HostedRowItem] = []
        private var renderedRevision: Int?
        private var renderedSize: CGSize?
        private var editorHeight: CGFloat?
        private var editorY: CGFloat?
        private var wallpaperTextSelectionColors: [String: CGColor] = [:]
        private let sampleMenu = MetaDisposable()
        private weak var shownSampleMenu: ContextMenu?

        var view: NSView { loom }

        init(preview: ChatLoomAppearancePreview, document: Document) {
            self.preview = preview
            let families: ChatLoomBubbleFamilies = preview.layout == .wallpaper ? .all : .configured
            let owner = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: families))
            self.owner = owner
            let state: [String: Value] = ["accent": .bool(preview.scrollsPreview), "padded": .bool(preview.layout == .settings)]
            let loom = LoomView(document: document, initialState: state, frame: .zero,
                                images: owner.imageChain(context: preview.interaction.context, base: nil),
                                media: { [weak owner] element, _ in
                                    owner?.mediaControl(source: element.style.image, size: element.frame.size)
                                }, trust: .app, rendersInitially: false, hostTextRegistry: owner.registry)
            self.loom = loom
            owner.installHostedLayers(on: loom)
            loom.backgroundToken = "clear"
            loom.acceptsFocus = preview.layout == .wallpaper
            if preview.layout == .wallpaper {
                loom.textSelectionColor = { [weak self] element in self?.wallpaperTextSelectionColors[element.style.id] }
            }
            loom.passesThroughUnpainted = !preview.scrollsPreview
            loom.onScroll = { [weak loom] scroll in
                guard scroll.style.id == "preview-scroll" else { return }
                loom?.runtime.set("scrollY", .double(scroll.scrollOffset.y))
            }
            loom.onEmit = { [weak self] action, args in
                guard let self, let index = args.first?.asInt, self.rows.indices.contains(index) else { return }
                let row = self.rows[index]
                if action == "reply", let item = row as? ChatCompactTextItem, let message = item.message {
                    self.preview.interaction.focusInputField()
                    ChatHistoryRowActions.openReplyMessage(message, interaction: self.preview.interaction)
                } else if action == "sampleMenu", let event = self.loom.menuEvent {
                    if let item = row as? ChatCompactTextItem, let message = item.message {
                        let text = self.sampleMenuText(item.body, index: index, event: event)
                        self.showSampleMenu(for: message, entry: item.entry, text: text,
                                            actions: item.historyRowActions, index: index, event: event)
                    } else if let item = row as? ChatLoomHistoryServiceItem, let message = item.message {
                        self.showSampleMenu(for: message, entry: item.entry, text: nil,
                                            actions: item.historyRowActions, index: index, event: event)
                    }
                }
            }
            owner.rowItem = { [weak self] index in
                guard let self, self.rows.indices.contains(index) else { return nil }
                return self.rows[index]
            }
        }

        deinit {
            sampleMenu.dispose()
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            let size = element.frame.size
            guard size.width > 0, size.height > 0, let presentation = preview.presentation else { return }
            let editor = preview.layout == .editor && presentation.bubbled ? EditorViewport(element) : nil
            if renderedRevision == preview.revision, renderedSize == size, editorHeight == editor?.height {
                if let editor, editorY != editor.y {
                    editorY = editor.y
                    loom.runtime.set("editorY", .double(editor.y))
                    loom.updateNow()
                }
                return
            }
            sampleMenu.set(nil)
            editorHeight = editor?.height
            editorY = editor?.y
            let scroll = loom.element(id: "preview-scroll")
            let reload = renderedRevision != preview.revision
            if reload { shownSampleMenu = nil }
            let tracksBottom = reload || (scroll?.sticksToBottom ?? true)
            renderedRevision = preview.revision
            renderedSize = size
            leases.forEach(owner.end)
            leases.removeAll(keepingCapacity: true)
            wallpaperTextSelectionColors.removeAll(keepingCapacity: true)
            let viewport = CGRect(x: 0, y: preview.layout == .wallpaper ? size.height : 0,
                                  width: size.width, height: editor?.height ?? size.height)
            preview.interaction.getGradientOffsetRect = { viewport }
            let measured = preview.rows(width: size.width)
            rows = preview.layout == .accent || preview.layout == .wallpaper ? Array(measured.reversed()) : measured

            var drawingTheme = theme
            drawingTheme.imageScale = presentation.scaleFactor
            drawingTheme.colors["settingsPreviewBubbleIncoming"] = presentation.chat.bubbleBackgroundColor(true, true).cgColor
            drawingTheme.colors["settingsPreviewChatBackground"] = presentation.colors.chatBackground.cgColor
            if preview.offersSampleMenus {
                drawingTheme.colors["settingsPreviewMenuBackground"] = presentation.colors.selectMessage.cgColor
            }
            drawingTheme.colors["settingsPreviewBubbleOutgoing"] = presentation.chat.bubbleBackgroundColor(false, true).cgColor
            drawingTheme.images = { [weak owner] name in owner?.images.image(name) }
            let spacing = preview.scrollsPreview ? 10.0 : 0
            let contentHeight = rows.reduce(spacing) { $0 + $1.height }
            let maxScroll = max(0, contentHeight - size.height)
            let scrollY = tracksBottom ? maxScroll : min(scroll?.scrollOffset.y ?? 0, maxScroll)
            var prepared: [(ChatLoomTextBubble?, Value)] = []
            for (index, row) in rows.enumerated() {
                guard let item = row as? ChatCompactTextItem else {
                    prepared.append((nil, .null))
                    continue
                }
                var bubble = ChatLoomTextBubble.make(item, width: item.width, textOffset: 0)
                let rect = Self.appendReply(item, to: &bubble, theme: &drawingTheme, key: index)
                prepared.append((bubble, rect))
            }

            let palette = drawingTheme.identity
            let textureHeight = (editor?.height ?? (preview.layout == .theme ? 350 : size.height)) + 60
            var rowY = preview.scrollsPreview ? max(0, size.height - contentHeight) : 0
            let values = prepared.enumerated().map { index, row -> Value in
                let item = self.rows[index]
                defer { rowY += item.height }
                let lease = NSObject()
                leases.append(lease)
                if let notice = item as? ChatLoomHistoryServiceItem,
                   let service = ChatLoomDrawnService.service(notice, width: size.width) {
                    owner.begin(lease, key: index, revision: preview.revision, palette: palette, candidate: .service(service))
                    return .record(["key": .int(index), "height": .double(item.height),
                                    "service": owner.presentation(key: index, revision: preview.revision),
                                    "menu": .bool(preview.offersSampleMenus)])
                }
                owner.begin(lease, key: index, revision: preview.revision, palette: palette,
                            candidate: row.0.map { .bubble($0) } ?? .hosted)
                let value = owner.presentation(key: index, revision: preview.revision)
                guard let item = item as? ChatCompactTextItem, case .record(var bubble) = value else {
                    return .record(["key": .int(index), "height": .double(item.height), "bubble": .null, "fill": .null, "reply": .null])
                }
                if row.1 != .null, let boxes = bubble["boxes"]?.asList, !boxes.isEmpty,
                   case .record(var box) = boxes[boxes.count - 1] {
                    box["c"] = .string("settingsPreviewReply\(index)")
                    bubble["boxes"] = .list(Array(boxes.dropLast()) + [.record(box)])
                }
                let inset = preview.layout == .settings && (!item.isBubbled || !item.isIncoming) ? size.width - item.width : 0
                if inset > 0 {
                    for field in item.isBubbled ? ["x", "tx", "dx", "ex", "sx", "rx"] : ["dx", "ex", "sx", "rx"] {
                        bubble[field] = .double((bubble[field]?.asDouble ?? 0) + inset)
                    }
                }
                let fill: Value = item.isBubbled ? .record([
                    "gradient": .bool(preview.layout != .settings && !item.isIncoming),
                    "base": .string(item.isIncoming ? "settingsPreviewBubbleIncoming" : "settingsPreviewBubbleOutgoing"),
                    "rowY": .double(rowY), "width": .double(size.width), "height": .double(textureHeight)
                ]) : .null
                bubble["list"] = .bool(true)
                let selectsBody = preview.layout == .wallpaper
                if selectsBody { bubble["hb"] = .bool(true) }
                let background: Value = (preview.scrollsPreview || preview.layout == .editor) && item.isList ? .string("settingsPreviewChatBackground") : .null
                var values: [String: Value] = ["key": .int(index), "height": .double(item.height), "bubble": .record(bubble),
                                               "fill": fill, "reply": row.1, "background": background]
                if preview.layout == .editor, let accessibility = Self.editorAccessibility(item) {
                    var group: [String: Value] = ["label": .string(accessibility.label), "value": .string(accessibility.value)]
                    if let body = item.body {
                        group["body"] = .record(["text": .string(body.attributedString.string),
                                                  "width": .double(body.layoutSize.width), "height": .double(body.layoutSize.height)])
                    }
                    values["ax"] = .record(group)
                }
                if selectsBody {
                    let bodyID = Self.wallpaperBodyID(index)
                    values["selectableBody"] = .string(bodyID)
                    wallpaperTextSelectionColors[bodyID] = presentation.chat.selectText(item.isIncoming, item.isBubbled).cgColor
                }
                if preview.offersSampleMenus {
                    values["menu"] = .bool(true)
                    if item.isList { values["menuBackground"] = .string("settingsPreviewMenuBackground") }
                }
                return .record(values)
            }
            loom.performPresentationUpdate {
                if reload { scroll?.sticksToBottom = true }
                loom.theme = drawingTheme
                loom.setFrameSize(size)
                loom.runtime.set("rows", .list(values))
                loom.runtime.set("scrollY", .double(scrollY))
                if preview.layout == .editor {
                    loom.runtime.set("editorY", editor.map { .double($0.y) } ?? .null)
                }
                if preview.offersSampleMenus && reload { loom.runtime.set("sampleMenuRow", .null) }
                loom.updateNow()
            }
        }

        private static func wallpaperBodyID(_ index: Int) -> String {
            "wallpaperMessageBody\(index)"
        }

        private func sampleMenuText(_ body: ChatHostSelectableText?, index: Int, event: NSEvent) -> ChatDrawnSelectableText? {
            guard preview.layout == .wallpaper, let body,
                  let element = loom.element(id: Self.wallpaperBodyID(index)),
                  loom.hasTextSelection(in: element), let range = loom.selectedTextRange,
                  range.upperBound <= body.attributedString.length,
                  !loom.rect(of: element).contains(loom.convert(event.locationInWindow, from: nil)) else { return body }
            let text = ChatHostSelectableText(host: body.host, string: body.attributedString,
                                              interactions: body.interactions, mayItems: body.mayItems,
                                              alwaysStaticItems: body.alwaysStaticItems, selectText: body.selectText,
                                              disableTooltips: true)
            text.selectedRange = TextSelectedRange(range: range, color: body.selectText, def: true)
            return text
        }

        private func showSampleMenu(for message: Message, entry: ChatHistoryEntry, text: ChatDrawnSelectableText?,
                                    actions: ChatHistoryRowActions, index: Int, event: NSEvent) {
            guard preview.offersSampleMenus, let window = loom.window else { return }
            let revision = preview.revision
            let items = chatMenuItems(for: message, entry: entry, textLayout: text.map { ($0, nil) },
                                      chatInteraction: preview.interaction, source: .settingsPreview)
                |> deliverOnMainQueue |> take(1)
            let sources = ChatLoomDrawnRowNative.rowMenuSources(items, addition: actions.menuAdditionView(), side: actions.menuSideView())
            sampleMenu.set(sources.start(next: { [weak self, weak window] items, topWindow, sideWindow in
                guard let self, let window, self.loom.window === window else { return }
                let menu = ContextMenu(presentation: actions.menuPresentation)
                menu.items = items
                menu.topWindow = topWindow
                menu.sideWindow = sideWindow
                menu.onShow = { [weak self] menu in
                    guard let self, self.preview.revision == revision else { return }
                    self.shownSampleMenu = menu
                    self.loom.runtime.set("sampleMenuRow", .int(index))
                    self.loom.updateNow()
                }
                menu.onClose = { [weak self, weak menu] in
                    guard let self, let menu, self.shownSampleMenu === menu else { return }
                    self.shownSampleMenu = nil
                    self.loom.runtime.set("sampleMenuRow", .null)
                    self.loom.updateNow()
                    self.preview.interaction.focusInputField()
                }
                AppMenu.show(menu: menu, event: event, for: self.loom)
            }))
        }

        private static func editorAccessibility(_ item: ChatCompactTextItem) -> ChatMessageAccessibility? {
            guard let message = item.message else { return nil }
            let accountPeerId = item.context.peerId
            let reply = message.replyAttribute.flatMap { message.associatedMessages[$0.messageId] }.map { source in
                ChatMessageAccessibility.Reply(authorName: source.author?.displayTitle,
                                               isIncoming: source.effectivelyIncoming(accountPeerId), text: source.text)
            }
            let kind = ChatMessageAccessibility.kind(for: message)
            let date = ChatMessageAccessibility.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))
            return ChatMessageAccessibility(kind: kind, isIncoming: message.effectivelyIncoming(accountPeerId),
                                            authorName: message.author?.displayTitle, announceAuthor: false,
                                            caption: ChatMessageAccessibility.caption(for: message, kind: kind), date: date,
                                            status: .sent(read: item.isRead, played: nil), reply: reply)
        }

        private static func appendReply(_ item: ChatCompactTextItem, to bubble: inout ChatLoomTextBubble?, theme: inout LoomTheme, key: Int) -> Value {
            guard var prepared = bubble, let reply = item.previewReply, let geometry = item.geometry,
                  ChatAccessoryView.canHostInLayer(reply) else { return .null }
            let headerHeight = item.isList ? item.listAuthor?.layoutSize.height : item.chrome.header?.author.layoutSize.height
            let top = item.isList ? ChatCompactRowGeometry.listTopOffset : ChatCompactRowGeometry.topOffset
            let y = headerHeight.map { top + $0 + (item.isList ? 7 : 5) } ?? top + (item.isList ? 0 : 3)
            let box = CGRect(origin: CGPoint(x: geometry.contentFrame.minX, y: y), size: reply.size)
            let modern = reply.modelType == .modern
            let barFrame = modern ? CGRect(x: 0, y: 0, width: 3, height: box.height)
                : CGRect(x: 0, y: reply.topOffset, width: 2, height: box.height - reply.topOffset)
            let bar: ChatLoomTextBubble.Check? = reply.drawLine
                ? ChatLoomReplyBar.image(colors: reply.presentation.colors, size: barFrame.size,
                                         scale: item.presentation.scaleFactor).map { .init(image: $0, frame: barFrame) }
                : nil
            let background = modern ? reply.presentation.colors.main.withAlphaComponent(0.1) : reply.presentation.background
            prepared.extras.boxes.append(.init(frame: box, color: background, radius: modern ? .cornerRadius : 0, bar: bar))
            if let header = reply.header {
                let origin = CGPoint(x: box.minX + reply.leftInset + reply.mediaInset, y: box.minY + reply.topOffset + 2)
                guard let families = ChatLoomTextBubble.textFamilies(header) else { return .null }
                prepared.families.formUnion(families)
                prepared.extras.parts.append(.init(suffix: "preview-reply-header",
                                                   text: .init(header, drawingSize: header.layoutSize, origin: origin)))
            }
            if let text = reply.message {
                let origin = CGPoint(x: box.minX + reply.leftInset,
                                     y: box.minY + (reply.header?.layoutSize.height ?? 0) + reply.topOffset + 2)
                let string = NSMutableAttributedString(attributedString: text.attributedString)
                string.removeAttribute(.selectedColor, range: NSRange(location: 0, length: string.length))
                let layout = TextViewLayout(string, maximumNumberOfLines: text.maximumNumberOfLines, truncationType: text.truncationType,
                                            strokeLinks: text.strokeLinks, alwaysStaticItems: text.alwaysStaticItems, truncatingColor: text.truncatingColor)
                layout.penFlush = text.penFlush
                layout.measure(width: text.constrainedWidth)
                guard layout.layoutSize == text.layoutSize, let families = ChatLoomTextBubble.textFamilies(layout) else { return .null }
                prepared.families.formUnion(families)
                prepared.extras.parts.append(.init(suffix: "preview-reply-text",
                                                   text: .init(layout, drawingSize: layout.layoutSize, origin: origin)))
            }
            if let quote = reply.quoteIcon {
                let size = quote.backingSize
                prepared.extras.marks.append(.init(image: quote, frame: CGRect(x: box.maxX - size.width - 2, y: box.minY + 2,
                                                                              width: size.width, height: size.height)))
            }
            prepared.extras.regions.append((.reply, box))
            prepared.families.insert(.headers)
            bubble = prepared
            theme.colors["settingsPreviewReply\(key)"] = background.cgColor
            let label = [reply.header, reply.message].compactMap { $0?.attributedString }
                .map(TGUIKitAccessibility.spokenText).filter { !$0.isEmpty }.joined(separator: ". ")
            return .record(["x": .double(box.minX), "y": .double(box.minY), "w": .double(box.width), "h": .double(box.height),
                            "label": .string(label)])
        }
    }
}
