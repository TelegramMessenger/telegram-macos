import Cocoa
import CoreText
import TGUIKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI
import ShortPeerRow

enum PeerInfoEditPeerRows {
    static let resetPhotoAvatarSize = NSMakeSize(30, 30)

    struct Layout: Equatable {
        let avatar: NSRect
        let text: NSPoint
        let border: NSRect?
    }

    static func folds<Context>(_ entry: UserInfoEntry<Context>) -> Bool {
        switch entry {
        case .resetPhoto, .botLinkedCommunity:
            return true
        default:
            return false
        }
    }

    static func handles(_ model: PeerInfoRowItem) -> Bool {
        model is UserInfoResetPhotoItem || model is PeerInfoLinkedPeerItem
    }

    static func resetPhotoLayout(height: CGFloat, blockWidth: CGFloat, inner: NSEdgeInsets, textSize: NSSize, border: Bool) -> Layout {
        let avatar = resetPhotoAvatarSize
        let textX = inner.left * 2 + 24
        return Layout(
            avatar: NSMakeRect(inner.left, round((height - avatar.height) / 2), avatar.width, avatar.height),
            text: NSMakePoint(textX, round((height - textSize.height) / 2)),
            border: border ? NSMakeRect(inner.left, height - .borderSize, max(0, blockWidth - inner.left - inner.right), .borderSize) : nil
        )
    }

    static func linkedPeerLayout(height: CGFloat, blockWidth: CGFloat, inner: NSEdgeInsets, photoSize: NSSize, titleSize: NSSize, border: Bool) -> Layout {
        let textInset = photoSize.width + min(10, inner.left)
        let containerWidth = blockWidth - inner.left - inner.right
        return Layout(
            avatar: NSMakeRect(inner.left, round((height - photoSize.height) / 2), photoSize.width, photoSize.height),
            text: NSMakePoint(inner.left + textInset, round((height - titleSize.height) / 2)),
            border: border ? NSMakeRect(inner.left + textInset, height - .borderSize, max(0, containerWidth - textInset), .borderSize) : nil
        )
    }

    static func linkedPeerTitleWidth(tableWidth: CGFloat, inner: NSEdgeInsets, outer: NSEdgeInsets, textInset: CGFloat,
                                     isScam: Bool, isFake: Bool) -> CGFloat {
        let badgeWidth: CGFloat = (isScam ? 20 : 0) + (isFake ? 20 : 0)
        return max(1, tableWidth - inner.left - inner.right - outer.left - outer.right - textInset - badgeWidth)
    }

    static func pressColor(_ customTheme: PeerInfoRowTheme?) -> String {
        guard let customTheme else { return "highlight" }
        return customTheme.highlightColor.alphaComponent == 0 ? "clear" : PeerInfoLoomRowsItem.hex(customTheme.highlightColor)
    }

    static func record(_ model: PeerInfoRowItem, index: Int, text: PeerInfoEditPeerText) -> Value? {
        if let row = model as? UserInfoResetPhotoItem {
            return resetPhotoRecord(row, index: index, text: text)
        }
        if let row = model as? PeerInfoLinkedPeerItem {
            return linkedPeerRecord(row, index: index, text: text)
        }
        return nil
    }

    static func avatarPeers(_ models: [PeerInfoRowItem]) -> [Peer] {
        models.compactMap { model -> Peer? in
            if let row = model as? UserInfoResetPhotoItem { return row.user }
            if let row = model as? PeerInfoLinkedPeerItem { return row.peer }
            return nil
        }
    }

    static func tap(_ model: PeerInfoRowItem) {
        if model.enabled {
            model.action()
        } else {
            (model as? PeerInfoActionRowItem)?.disabledAction?()
        }
    }

    private static func resetPhotoRecord(_ row: UserInfoResetPhotoItem, index: Int, text: PeerInfoEditPeerText) -> Value {
        let title = text.title(.resetPhoto, source: row.name, width: row.nameWidth)
        let layout = resetPhotoLayout(height: row.height, blockWidth: row.blockWidth, inner: row.viewType.innerInset,
                                      textSize: title.size, border: row.hasBorder)
        return actionRecord(row, index: index, peerId: row.user.id, layout: layout, title: title.record(x: layout.text.x, y: layout.text.y),
                            label: row.accessibilityLabel ?? "", borderColor: row.customTheme?.borderColor ?? theme.colors.border)
    }

    private static func linkedPeerRecord(_ row: PeerInfoLinkedPeerItem, index: Int, text: PeerInfoEditPeerText) -> Value {
        let inner = row.viewType.innerInset
        let grayText = row.customTheme?.grayTextColor ?? theme.colors.grayText
        let name = NSAttributedString.initialize(string: row.peer.displayTitle, color: row.enabled ? theme.colors.text : grayText, font: .medium(.title))
        let width = linkedPeerTitleWidth(tableWidth: row.width, inner: inner, outer: row.inset, textInset: row.textInset,
                                         isScam: row.peer.isScam, isFake: row.peer.isFake)
        let title = text.title(.linkedCommunity, source: name, width: width)
        var border = false
        if case let .modern(position, _) = row.viewType {
            border = position.border
        }
        let layout = linkedPeerLayout(height: row.height, blockWidth: row.blockWidth, inner: inner, photoSize: row.photoSize,
                                      titleSize: title.size, border: border)
        let clip = CGRect(x: inner.left, y: 0, width: max(0, row.blockWidth - inner.left - inner.right), height: row.height)
        return actionRecord(row, index: index, peerId: row.peer.id, layout: layout, title: title.record(x: layout.text.x, y: layout.text.y, clip: clip),
                            label: row.accessibilityLabel ?? "", borderColor: row.customTheme?.borderColor ?? theme.colors.border)
    }

    private static func actionRecord(_ row: PeerInfoRowItem, index: Int, peerId: PeerId, layout: Layout, title: Value,
                                     label: String, borderColor: NSColor) -> Value {
        var values: [String: Value] = [
            "id": .string("a\(index)"), "kind": "action", "index": .int(index), "height": .double(Double(row.height)),
            "icon": .record([
                "image": .string(LoomPeerAvatars.name(peerId)),
                "x": .double(Double(layout.avatar.minX)), "y": .double(Double(layout.avatar.minY)),
                "width": .double(Double(layout.avatar.width)), "height": .double(Double(layout.avatar.height)),
            ]),
            "title": title,
            "label": .string(label),
            "pressColor": .string(pressColor(row.customTheme)),
        ]
        if let border = layout.border {
            values["border"] = .record([
                "x": .double(Double(border.minX)), "y": .double(Double(border.minY)),
                "w": .double(Double(border.width)), "h": .double(Double(border.height)),
                "color": .string(PeerInfoLoomRowsItem.hex(borderColor)),
            ])
        }
        let radius = Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)
        values["topRadius"] = .double(row.cardCorners.contains(.topLeft) ? radius : 0)
        values["bottomRadius"] = .double(row.cardCorners.contains(.bottomLeft) ? radius : 0)
        return .record(values)
    }
}

final class PeerInfoEditPeerText {
    enum Kind: String {
        case resetPhoto
        case linkedCommunity
        case topicsFooter
        case discussionFooter
        case photoFooter
        case botFooter
        case notesFooter
        case aboutFooter
    }

    enum ActionPart: String {
        case title
        case value
        case badge
    }

    struct Title {
        let source: NSAttributedString
        let width: CGFloat
        let size: CGSize
        let spans: Value
        let appearanceColor: NSColor?

        func record(x: CGFloat, y: CGFloat, clip: CGRect? = nil, background: String? = nil) -> Value {
            var fields: [String: Value] = [
                "hosted": .bool(true), "spans": spans,
                "x": .double(x), "y": .double(y),
                "w": .double(size.width), "h": .double(size.height),
            ]
            if let clip {
                fields["clip"] = .record(["x": .double(clip.minX), "w": .double(clip.width), "h": .double(clip.height)])
            }
            if let background {
                fields["background"] = .string(background)
            }
            return .record(fields)
        }
    }

    let registry: LoomHostText
    let prefix: String
    var backingScale: CGFloat = System.backingScale
    private var titles: [Kind: Title] = [:]
    private var actionTitles: [String: Title] = [:]
    private var usedActionTitles: Set<String> = []
    private var footerSelections: [Kind: (text: String, range: NSRange)] = [:]

    init(registry: LoomHostText = LoomHostText(keepsTextForRegistration: true), prefix: String = "") {
        self.registry = registry
        self.prefix = prefix
    }

    func reset() {
        for id in titles.keys.map(\.rawValue) + Array(actionTitles.keys) {
            registry.unregister(prefix + id)
        }
        titles.removeAll()
        actionTitles.removeAll()
        usedActionTitles.removeAll()
        footerSelections.removeAll()
    }

    func title(_ kind: Kind, source: NSAttributedString, width: CGFloat) -> Title {
        let singleLine = kind == .linkedCommunity
        let tokenColor: NSColor? = singleLine ? (backingScale == 1 ? .clear : .black) : nil
        if let title = titles[kind], title.width == width, title.appearanceColor == tokenColor, title.source.isEqual(to: source) {
            return title
        }

        let layout = tokenColor.flatMap { Self.truncatedTitle(source, width: width, color: $0) }
            ?? TextSystem.shapeAttributedText(source, maxWidth: width, alignment: singleLine ? .leading : .natural, lineLimit: singleLine ? 1 : nil)
        let title = register(kind.rawValue, source: source, width: width, layout: layout, appearanceColor: tokenColor)
        titles[kind] = title
        return title
    }

    func footer(_ item: PeerInfoEditFooterItem) -> Title {
        let kind = item.kind
        if let selection = footerSelections[kind], selection.text != item.source.string {
            footerSelections[kind] = nil
        }
        let size = item.layout?.size ?? .zero
        if let title = titles[kind], title.width == item.textWidth, title.size == size, title.source.isEqual(to: item.source) {
            return title
        }
        let title = register(kind.rawValue, source: item.source, width: item.textWidth, layout: item.layout)
        titles[kind] = title
        return title
    }

    func selectedFooterText(_ item: PeerInfoEditFooterItem, proposed: NSRange?) -> (range: NSRange, text: NSAttributedString)? {
        let range: NSRange
        if let selection = footerSelections[item.kind], selection.text == item.source.string {
            range = selection.range
        } else if let proposed {
            range = proposed
        } else {
            return nil
        }
        guard range.location >= 0, range.location < item.source.length, range.length > 0,
              range.length <= item.source.length - range.location else { return nil }
        footerSelections[item.kind] = (item.source.string, range)
        return (range, item.source.attributedSubstring(from: range))
    }

    func action(_ part: ActionPart, index: Int, source: NSAttributedString, width: CGFloat, badgeFill: NSColor? = nil) -> Title {
        let id = "action:\(index):\(part.rawValue)"
        usedActionTitles.insert(id)
        if let title = actionTitles[id], title.width == width, title.appearanceColor == badgeFill, title.source.isEqual(to: source) {
            return title
        }
        let text = TextSystem.shapeAttributedText(source, maxWidth: max(1, width), alignment: .natural, lineLimit: 1)
        let layout = badgeFill.map { Self.badgeLayout(text, source: source, fill: $0) } ?? text
        let title = register(id, source: source, width: width, layout: layout, appearanceColor: badgeFill)
        actionTitles[id] = title
        return title
    }

    private static func badgeLayout(_ text: LoomHostTextLayout?, source: NSAttributedString, fill: NSColor) -> LoomHostTextLayout? {
        let textSize = text?.size ?? .zero
        let badgeHeight = textSize.height + 7
        let size = CGSize(width: max(textSize.width + 8, badgeHeight), height: badgeHeight)
        let x = round((size.width - textSize.width) / 2)
        let y = round((size.height - textSize.height) / 2)
        let bounds = CGRect(origin: .zero, size: size)
        let ink = fill.cgColor
        let decoration = LoomHostTextDecoration(bounds: bounds) { context, pass, drawGlyphs in
            if case .full = pass {
                context.saveGState()
                context.round(size, size.height / 2)
                context.setFillColor(ink)
                context.fill(bounds)
                drawGlyphs()
                context.restoreGState()
            } else {
                drawGlyphs()
            }
        }
        return LoomHostTextLayout(lines: text?.lines ?? [], origins: text?.origins.map { CGPoint(x: $0.x + x, y: $0.y + y) } ?? [],
                                  size: size, lineHeight: text?.lineHeight ?? 0, string: source,
                                  paletteIdentity: 0, supported: true, decoration: decoration)
    }

    func finishActionRows() {
        for id in actionTitles.keys where !usedActionTitles.contains(id) {
            actionTitles[id] = nil
            registry.unregister(prefix + id)
        }
        usedActionTitles.removeAll(keepingCapacity: true)
    }

    private func register(_ id: String, source: NSAttributedString, width: CGFloat, layout: LoomHostTextLayout?,
                          appearanceColor: NSColor? = nil) -> Title {
        let id = prefix + id
        if let layout {
            let generation = registry.register(id, layout.withFixedColors())
            let spans = LoomHostText.spans(id: id, generation: generation, text: source.string)
            return Title(source: source, width: width, size: layout.size, spans: spans, appearanceColor: appearanceColor)
        }
        registry.unregister(id)
        return Title(source: source, width: width, size: .zero, spans: .list([]), appearanceColor: appearanceColor)
    }

    private static func truncatedTitle(_ source: NSAttributedString, width: CGFloat, color: NSColor) -> LoomHostTextLayout? {
        guard source.length > 0, let font = source.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }
        let line = CTLineCreateWithAttributedString(source)
        guard CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line) >= width else { return nil }
        let sourceToken = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let sourceLine = CTLineCreateTruncatedLine(line, width, .end, sourceToken) ?? sourceToken
        guard let firstRun = (CTLineGetGlyphRuns(sourceLine) as? [CTRun])?.first,
              (CTRunGetAttributes(firstRun) as NSDictionary)[kCTForegroundColorFromContextAttributeName] as? Bool == true else { return nil }
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: color]))
        let truncated = CTLineCreateTruncatedLine(line, width, .end, token) ?? token
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(lineHeight * 0.12)
        let textWidth = ceil(CTLineGetTypographicBounds(truncated, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(truncated))
        return LoomHostTextLayout(lines: [truncated], origins: [CGPoint(x: 0, y: lineHeight - spacing * 2)],
                                  size: CGSize(width: textWidth, height: lineHeight + spacing), lineHeight: lineHeight,
                                  string: source, paletteIdentity: 0, supported: true)
    }

    func reconcile(_ models: [PeerInfoRowItem], footerKinds: Set<Kind> = []) {
        if !models.contains(where: { $0 is UserInfoResetPhotoItem }) {
            remove(.resetPhoto)
        }
        if !models.contains(where: { $0 is PeerInfoLinkedPeerItem }) {
            remove(.linkedCommunity)
        }
        for kind in [Kind.topicsFooter, .discussionFooter, .photoFooter, .botFooter, .notesFooter, .aboutFooter] where !footerKinds.contains(kind) {
            remove(kind)
            footerSelections[kind] = nil
        }
    }

    private func remove(_ kind: Kind) {
        if titles.removeValue(forKey: kind) != nil {
            registry.unregister(prefix + kind.rawValue)
        }
    }
}

final class PeerInfoEditPeerRowImages: LoomImageSource {
    private let avatars: LoomPeerAvatars
    private let actions: PeerInfoLoomActionImages
    private var names: Set<String> = []

    init(account: Account, fallback: PeerInfoLoomActionImages) {
        self.actions = fallback
        avatars = LoomPeerAvatars(account: account, fallback: fallback, placeholderFont: { size in
            size.width <= PeerInfoEditPeerRows.resetPhotoAvatarSize.width ? .avatar(12) : .avatar(.text)
        })
    }

    func update(_ models: [PeerInfoRowItem]) {
        let peers = PeerInfoEditPeerRows.avatarPeers(models)
        names = Set(peers.map { LoomPeerAvatars.name($0.id) })
        avatars.update(peers)
    }

    func owns(_ name: String) -> Bool {
        names.contains(name) || actions.contains(name)
    }

    func handles(_ name: String) -> Bool {
        avatars.handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        avatars.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        avatars.inlineMedia(id, size: size, tint: tint)
    }
}
