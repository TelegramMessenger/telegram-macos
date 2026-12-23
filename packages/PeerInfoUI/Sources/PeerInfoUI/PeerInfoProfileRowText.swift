import InputDataUI; import ChatCore; import PlatformServices
import Foundation
import LoomAppKit
import InputView
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputTextView
import LoomCore
import LoomUI
import InlineStickerLayer

final class PeerInfoSectionTextItem: PeerInfoRowItem {
    var layout: LoomHostTextLayout?

    var textWidth: CGFloat {
        let inner = viewType.innerInset
        return max(1, blockWidth - inner.left - inner.right)
    }

    override var height: CGFloat {
        let inner = viewType.innerInset, stacked = viewType == .textBottomItem && LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1
        return (layout?.size.height ?? 0) + (stacked ? 22 : inset.top + inset.bottom + inner.top + inner.bottom)
    }

    static func captionText(_ text: PeerInfoRowTextType, textColor: PlatformColor, usesMediumEmphasis: Bool = false) -> PeerInfoRowText {
        let fontSize: CGFloat = 11.5
        let font = LoomFont.normal(fontSize)
        let emphasis: LoomFont = usesMediumEmphasis ? .medium(fontSize) : .bold(fontSize)
        switch text {
        case let .plain(value):
            return PeerInfoRowText(spans: LoomCaptionSpans.emphasized([.init(value, font: font, color: textColor.cgColor)], font: emphasis))
        case let .markdown(value, action):
            var spans: [LoomCoreTextBackend.Label.Span] = []
            LoomMarkdown.forEachLinkRun(value, keepUnmatchedBrackets: false) { run, target in
                var span = LoomCoreTextBackend.Label.Span(run, font: font, color: (target == nil ? textColor : theme.colors.link).cgColor)
                span.linkValue = target.map { LinkHooks.shared.callbackLink($0, action) }
                spans.append(span)
            }
            return PeerInfoRowText(spans: LoomCaptionSpans.emphasized(spans, font: emphasis))
        case let .spans(spans):
            return PeerInfoRowText(spans: LoomCaptionSpans.emphasized(spans, font: emphasis))
        case let .text(value):
            return value.emphasized(emphasis)
        }
    }
    typealias CodeHeader = (frame: CGRect, text: String)

    private let originalText: PeerInfoRowText
    private(set) var text: PeerInfoRowText
    private(set) var profileAppearance: PeerInfoCardAppearance?
    private var content: LoomCaptionContent
    private(set) var codeHeaders: [CodeHeader] = []

    static func make(_ size: NSSize, stableId: AnyHashable, text: PeerInfoRowTextType, viewType: PeerInfoViewType,
                     textColor: PlatformColor = theme.colors.listGrayText) -> PeerInfoSectionTextItem {
        return PeerInfoSectionTextItem(size, stableId: stableId, text: captionText(text, textColor: textColor), viewType: viewType, inset: PlatformEdgeInsets(top: 4, left: 20, bottom: 2, right: 20))
    }

    static func make(_ size: NSSize, stableId: AnyHashable, text: String, viewType: PeerInfoViewType,
                     textColor: PlatformColor = theme.colors.listGrayText) -> PeerInfoSectionTextItem {
        return PeerInfoSectionTextItem(size, stableId: stableId, text: captionText(.plain(text), textColor: textColor, usesMediumEmphasis: true), viewType: viewType, inset: PlatformEdgeInsets(left: 20, right: 20))
    }

    private init(_ size: NSSize, stableId: AnyHashable, text: PeerInfoRowText, viewType: PeerInfoViewType, inset: PlatformEdgeInsets) {
        originalText = text
        self.text = text
        content = text.content
        super.init(size, height: 0, stableId: stableId, viewType: viewType, inset: inset)
    }

    func updateProfileText(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        text = appearance.map { originalText.recolored($0.label, links: .white) } ?? originalText
        content = text.content
        if width > 0 {
            _ = makeSize(width, oldWidth: width)
        }
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let shape = content.measure(width: textWidth, lineLimit: nil)
        let measured = Self.makeValueLayout(content, shape: shape)
        layout = measured.layout
        codeHeaders = measured.codeHeaders
        return result
    }

    var linkValues: [Any] { content.links.map(\.value) }
    var shaped: LoomCoreTextBackend.Label { content.shaped }
    var spokenText: String { content.spokenText }

    func copyCode(_ index: Int, interactions: TextViewInteractions, in window: Window) {
        guard codeHeaders.indices.contains(index) else { return }
        (interactions.copyToClipboard ?? { Platform.current.pasteboard.copy($0) })(codeHeaders[index].text)
        LoomAppUI.toast(L.share.linkCopied, for: window)
    }

    static func makeValueLayout(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape) -> (layout: LoomHostTextLayout?, codeHeaders: [CodeHeader]) {
        let caption = LoomCaptionSurface.Presentation()
        caption.spoilersVisible = true
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: caption,
                                         usesNativeBlockArtwork: true, includesLinks: true)
        guard let hosted = surface.hosted else { return (nil, []) }
        let size = hosted.size
        let bounds = CGRect(origin: .zero, size: size)
        let spoilerBounds = CGRect(x: 0, y: 0, width: size.width + 4, height: size.height + 6)
        let headers: [CodeHeader] = surface.codeHeaders.compactMap { header in
            let frame = header.rect.intersection(bounds)
            guard !frame.isEmpty else { return nil }
            return (frame, content.codeText(from: header.firstLine))
        }
        let spoilerRanges = shape.lines.flatMap { line in
            content.spoilers.compactMap { $0.intersection(line.range) }
        }
        let spoilers = zip(spoilerRanges, surface.spoilerRects).compactMap { range, rect -> (range: NSRange, rect: CGRect)? in
            return rect.isEmpty ? nil : (range, rect)
        }
        let layout = LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins,
            size: size, lineHeight: hosted.lineHeight, string: content.shaped.string, paletteIdentity: 0, supported: true,
            links: hosted.links, fills: hosted.fills,
            spoilers: spoilers, decoration: hosted.decoration, spoilerMaskBounds: spoilerBounds)
        let emojis: [(range: NSRange, id: String, rect: CGRect)] = content.marks.compactMap { mark in
            guard let id = InlineStickerItem.loomEmojiId(mark.value),
                  let rect = layout?.embeddedRect(for: mark.range), rect.width > 10 else { return nil }
            return (mark.range, id, rect)
        }
        guard let layout, !emojis.isEmpty else { return (layout, headers) }
        let marked = LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                        string: content.shaped.string, paletteIdentity: 0, supported: true, links: layout.links,
                                        fills: layout.fills, spoilers: spoilers, emojis: emojis,
                                        decoration: layout.decoration, spoilerMaskBounds: spoilerBounds)
        return (marked, headers)
    }
}

enum PeerInfoProfileTextRow {
    static func username<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, addresses: [UserInfoAddress],
                                                           viewType: PeerInfoViewType, arguments: PeerInfoArguments<Context>,
                                                           share: ((String) -> Void)? = nil) -> TextAndLabelItem {
        let names = Value.list(addresses.map { .string($0.username) })
        let plan = PeerInfoRowPolicy.record("username", ["usernames": names, "share": .bool(share != nil), "sidebar": .bool(arguments.sidebar), "prefix": .string(arguments.context.meUrlPrefix)])
        let link = plan["primary"]?.asString ?? ""
        let interactions = TextViewInteractions()
        interactions.processURL = { link in
            guard let value = (link as? ChatHistoryInAppLinkValue)?.link else { return }
            let action = PeerInfoRowPolicy.record("usernameAction", ["usernames": names, "link": .string(value)])
            if action["fragment"] == .bool(true), let username = action["username"]?.asString {
                arguments.openFragment(.username(username, isMain: action["main"] == .bool(true)))
            } else {
                arguments.copy(value)
            }
        }
        interactions.localizeLinkCopy = LinkHooks.shared.globalLinkExecutor().localizeLinkCopy

        return TextAndLabelItem(size, stableId: stableId,
                                label: plan["label"]?.asString ?? "", copyMenuText: plan["copyTitle"]?.asString ?? "",
                                labelColor: theme.colors.text, text: plan["text"]?.asString ?? "", context: arguments.context,
                                viewType: viewType, profileStyle: true, profileShowsCopyButton: plan["copyButton"] == .bool(true), detectLinks: true,
                                isTextSelectable: plan["selectable"] == .bool(true),
                                callback: { share?(link) }, selectFullWord: plan["selectWhole"] == .bool(true), _copyToClipboard: { arguments.copy(link) },
                                linkInteractions: interactions, qrCode: { arguments.openQrStudio(from: $0) })
    }

    static func peerId<Context: AccountContextProtocol>(_ size: NSSize, stableId: Int, value: String,
                                                        viewType: PeerInfoViewType, arguments: PeerInfoArguments<Context>) -> TextAndLabelItem {
        TextAndLabelItem(size, stableId: stableId, label: "PEER ID", copyMenuText: L.text.copyText, text: value,
                         context: arguments.context, viewType: viewType, profileStyle: true, _copyToClipboard: { arguments.copy(value) })
    }

    static func verification(_ size: NSSize, stableId: Int, value: PeerVerification?, fallback: @autoclosure () -> String,
                             viewType: PeerInfoViewType) -> PeerInfoSectionTextItem {
        let description = value?.description ?? fallback()
        let color = theme.colors.listGrayText
        var spans = LoomCoreTextBackend.Label.SpanText()
        let icon = spans.append(clown, font: .normal(.text), color: value == nil ? nil : color.cgColor)
        spans.append(" " + description, font: .normal(.text), color: color.cgColor)
        let item = value.map { InlineStickerItem(source: .attribute(.init(fileId: $0.iconFileId, file: nil, emoji: clown))) }
            ?? .bundled(name: "Icon_Verified_Telegram", color: theme.colors.grayIcon, resize: false)
        var formats: [(range: NSRange, format: LoomCaptionSpans.Format)] = [(icon, .embedded(item))]
        for link in ChatHistoryLink.linkValues(in: spans.string, type: [.Url]) {
            spans.update(link.range) { $0.color = color.cgColor }
            formats.append((link.range, .link(link.value)))
        }
        return PeerInfoSectionTextItem.make(size, stableId: stableId, text: .text(PeerInfoRowText(LoomCaptionSpans(spans: spans.spans, formats: formats))), viewType: viewType)
    }
}


final class PeerInfoProfileRowText {
    private struct Label {
        let source: LoomCoreTextBackend.Label
        let width: CGFloat
        let size: CGSize
        let spans: Value
    }

    let registry: LoomHostText
    let prefix: String

    init(registry: LoomHostText = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true), prefix: String = "") {
        self.registry = registry
        self.prefix = prefix
    }

    private func hostRegister(_ id: String, _ layout: LoomHostTextLayout) -> UInt64 {
        registry.register(prefix + id, layout)
    }

    private func hostUnregister(_ id: String) {
        registry.unregister(prefix + id)
    }
    private var sectionSelections: [String: (row: AnyHashable, source: String, range: NSRange)] = [:]
    private var labels: [String: Label] = [:]

    func infoSpans(_ id: String, row: PeerInfoSectionTextItem, layout: LoomHostTextLayout?) -> Value? {
        guard let layout else {
            hostUnregister(id)
            labels[id] = nil
            sectionSelections[id] = nil
            return nil
        }
        let source = row.shaped
        let string = layout.string as String
        if let selection = sectionSelections[id], selection.row != row.stableId || selection.source != string {
            sectionSelections[id] = nil
        }
        if let previous = labels[id], previous.width == row.textWidth, previous.size == layout.size, previous.source == source {
            return previous.spans
        }
        let generation = hostRegister(id, layout.withFixedColors())
        let spans = LoomHostText.spans(id: prefix + id, generation: generation, text: string)
        labels[id] = Label(source: source, width: row.textWidth, size: layout.size, spans: spans)
        return spans
    }

    func keepInfoLabels(_ active: Set<String>) {
        for id in labels.keys.filter({ !active.contains($0) }) {
            hostUnregister(id)
            labels.removeValue(forKey: id)
        }
        sectionSelections = sectionSelections.filter { active.contains($0.key) }
    }

    func selectedText(_ row: PeerInfoSectionTextItem, index: Int, proposed: NSRange?) -> ChatTextCopy? {
        selectedText(row, id: "info-text/\(index)/section", source: row.text.string, proposed: proposed, copy: row.text.selection)
    }

    func trackFooter(_ row: PeerInfoEditFooterItem) {
        let id = row.kind.rawValue
        if let selection = sectionSelections[id], selection.row != row.stableId || selection.source != row.text.string {
            sectionSelections[id] = nil
        }
    }

    func selectedText(_ row: PeerInfoEditFooterItem, proposed: NSRange?) -> ChatTextCopy? {
        selectedText(row, id: row.kind.rawValue, source: row.text.string, proposed: proposed, copy: row.selectionText)
    }

    private func selectedText(_ row: PeerInfoRowItem, id: String, source: String, proposed: NSRange?,
                      copy: (NSRange) -> ChatTextCopy?) -> ChatTextCopy? {
        let retained = sectionSelections[id].flatMap { selection in
            selection.row == row.stableId && selection.source == source ? selection.range : nil
        }
        let length = source.utf16.count
        guard let range = retained ?? proposed, range.location >= 0, range.location < length,
              range.length > 0, range.length <= length - range.location, let text = copy(range) else { return nil }
        sectionSelections[id] = (row.stableId, source, range)
        return text
    }

    func reset() {
        for key in labels.keys { hostUnregister(key) }
        labels.removeAll()
        sectionSelections.removeAll()
    }
}
