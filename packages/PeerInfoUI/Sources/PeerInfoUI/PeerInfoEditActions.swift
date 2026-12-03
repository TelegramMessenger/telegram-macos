import Cocoa
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TGUIKit
import TelegramCore
import TelegramTheme
import TelegramUtils

enum PeerInfoEditActionKind {
    case row
    case standaloneFooter
    case gap
}

protocol PeerInfoEditActionEntry {
    var editActionKind: PeerInfoEditActionKind? { get }
}

extension UserInfoEntry: PeerInfoEditActionEntry {
    var editActionKind: PeerInfoEditActionKind? {
        switch self {
        case .botEditUsername, .botAffiliate, .verifyAccounts, .botEditIntro, .botEditCommands, .botEditSettings,
             .suggestBirthday, .setPhoto, .deleteContact, .botRemoveFromCommunity:
            return .row
        case .resetPhoto, .botLinkedCommunity:
            return PeerInfoEditPeerRows.folds(self) ? .row : nil
        case .botEditInfo, .setPhotoInfo, .setNotesInfo:
            return .standaloneFooter
        case .section:
            return .gap
        default:
            return nil
        }
    }
}

extension GroupInfoEntry: PeerInfoEditActionEntry {
    var editActionKind: PeerInfoEditActionKind? {
        switch self {
        case .groupTypeSetup, .preHistory, .reactions, .welcomeMessages, .inviteLinks, .requests, .permissions, .administrators,
             .toggleForum, .color, .linkedChannel, .groupStickerset, .members, .blocked, .recentActions, .addToCommunity, .leave,
             .autoDeleteMessages:
            return .row
        case .groupAboutDescription, .forumInfo:
            return .standaloneFooter
        case .section:
            return .gap
        default:
            return nil
        }
    }
}

extension ChannelInfoEntry: PeerInfoEditActionEntry {
    var editActionKind: PeerInfoEditActionKind? {
        switch self {
        case .link, .inviteLinks, .requests, .reactions, .welcomeMessages, .color, .postSuggestion, .autotranslate, .discussion, .leave:
            return .row
        case .aboutDesc, .discussionDesc:
            return .standaloneFooter
        case .section:
            return .gap
        default:
            return nil
        }
    }
}

extension PeerInfoLoomEditEntry {
    static func actionCardSection(_ entry: PeerInfoEntry) -> Int {
        1_000_000 + (entry.stableId.hashValue & 0xffffff)
    }

    static func actionKind(_ entry: PeerInfoEntry) -> PeerInfoEditActionKind? {
        (entry as? PeerInfoEditActionEntry)?.editActionKind
    }

    static func foldActions(_ entries: [PeerInfoEntry], enabled: Bool, theme: PeerInfoRowTheme?, environment: LoomUIEnvironment?,
                            session: Int, contactEditPeer: TelegramUser? = nil) -> [PeerInfoEntry] {
        guard enabled else { return entries }
        var result: [PeerInfoEntry] = []
        var index = entries.startIndex
        while index < entries.endIndex {
            let entry = entries[index]
            let kind = actionKind(entry)
            if kind == .standaloneFooter {
                let card = PeerInfoEditCard(section: actionCardSection(entry), kind: "rows", fields: [], rowRange: 0 ..< 1)
                result.append(PeerInfoLoomEditEntry(session: session, rows: [entry], cards: [card],
                                                    contactEditTheme: theme, environment: environment, contactEditPeer: contactEditPeer))
                index += 1
                continue
            }
            guard kind != nil, kind != .gap else {
                result.append(entries[index])
                index += 1
                continue
            }
            var end = index
            while end < entries.endIndex, let nextKind = actionKind(entries[end]), nextKind != .standaloneFooter {
                end += 1
            }
            while end > index, actionKind(entries[end - 1]) == .gap {
                end -= 1
            }
            let run = Array(entries[index ..< end])
            if let previous = result.last as? PeerInfoLoomEditEntry, previous.session == session, !previous.isStandaloneFooter {
                result.removeLast()
                result.append(previous.appendingActions(run))
            } else if let gap = result.last, actionKind(gap) == .gap,
                      let previous = result.dropLast().last as? PeerInfoLoomEditEntry, previous.session == session, !previous.isStandaloneFooter {
                result.removeLast(2)
                result.append(previous.appendingActions([gap] + run))
            } else {
                let card = PeerInfoEditCard(section: actionCardSection(run[0]), kind: "rows", fields: [], rowRange: 0 ..< run.count)
                result.append(PeerInfoLoomEditEntry(session: session, rows: run, cards: [card], contactEditTheme: theme,
                                                    environment: environment, contactEditPeer: contactEditPeer))
            }
            index = end
        }
        return result
    }
}

final class PeerInfoEditFooterItem: PeerInfoRowItem {
    let kind: PeerInfoEditPeerText.Kind
    let source: NSAttributedString
    let linkValues: [String: Any]
    private(set) var layout: LoomHostTextLayout?
    private let shapedSource: NSAttributedString
    private let links: [(range: NSRange, target: String)]

    init(_ size: NSSize, stableId: AnyHashable, kind: PeerInfoEditPeerText.Kind, text: String, viewType: PeerInfoViewType,
         textColor: NSColor = theme.colors.listGrayText, linkAction: ((String) -> Void)? = nil) {
        self.kind = kind
        let fontSize: CGFloat = 11.5
        let font = NSFont.normal(fontSize)
        let source: NSMutableAttributedString
        if let linkAction {
            let attributes = MarkdownAttributes(
                body: MarkdownAttributeSet(font: font, textColor: textColor),
                bold: MarkdownAttributeSet(font: .bold(fontSize), textColor: textColor),
                link: MarkdownAttributeSet(font: font, textColor: theme.colors.link),
                linkAttribute: { (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink($0, linkAction)) }
            )
            source = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(text, attributes: attributes))
            source.detectBoldColorInString(with: .bold(fontSize))
        } else {
            source = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor])
            source.detectBoldColorInString(with: .medium(fontSize))
        }
        self.source = source
        let shaped = NSMutableAttributedString(attributedString: source)
        var links: [(range: NSRange, target: String)] = []
        var linkValues: [String: Any] = [:]
        source.enumerateAttribute(.link, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            guard let value else { return }
            let target = "\(kind.rawValue):\(links.count)"
            links.append((range, target))
            linkValues[target] = value
            shaped.addAttribute(.link, value: target, range: range)
        }
        self.shapedSource = shaped
        self.links = links
        self.linkValues = linkValues
        let usesMarkdownInsets = kind == .botFooter || kind == .notesFooter
        let inset = NSEdgeInsets(left: 20, right: 20, top: usesMarkdownInsets ? 4 : 0, bottom: usesMarkdownInsets ? 2 : 0)
        super.init(size, height: 0, stableId: stableId, viewType: viewType, inset: inset)
    }

    var textWidth: CGFloat {
        let inner = viewType.innerInset
        return max(1, blockWidth - inner.left - inner.right)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let measured = TextSystem.shapeAttributedText(shapedSource, maxWidth: textWidth, alignment: .natural)
        if let measured, !links.isEmpty {
            layout = LoomHostTextLayout(lines: measured.lines, origins: measured.origins, size: measured.size,
                                       lineHeight: measured.lineHeight, string: shapedSource,
                                       paletteIdentity: 0, supported: true, links: links)
        } else {
            layout = measured
        }
        return result
    }

    override var height: CGFloat {
        let inner = viewType.innerInset
        return (layout?.size.height ?? 0) + inset.top + inset.bottom + inner.top + inner.bottom
    }

    override var accessibilityLabel: String? {
        let label = TGUIKitAccessibility.spokenText(source)
        return label.isEmpty ? nil : label
    }

    private var onlyLink: Any? {
        guard links.count == 1, let link = links.first else { return nil }
        let whole = source.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let part = source.attributedSubstring(from: link.range).string.trimmingCharacters(in: .whitespacesAndNewlines)
        return !whole.isEmpty && whole == part ? linkValues[link.target] : nil
    }

    override var accessibilityRole: NSAccessibility.Role? {
        if onlyLink != nil { return .link }
        return links.isEmpty ? .staticText : nil
    }

    override var accessibilityIncludesChildren: Bool { !links.isEmpty && onlyLink == nil }

    override func accessibilityPerformPress() -> Bool {
        guard let onlyLink else { return super.accessibilityPerformPress() }
        LinkHooks.shared.globalLinkExecutor().processURL(onlyLink)
        return true
    }

    func record(index: Int, text: PeerInfoEditPeerText) -> Value {
        let label = text.footer(self)
        let inner = viewType.innerInset
        return .record([
            "id": .string("a\(index)"), "kind": "footer", "index": .int(index),
            "spans": label.spans, "exposesLinks": .bool(accessibilityIncludesChildren),
            "textX": .double(inner.left), "textY": .double(inset.top + inner.top),
            "textWidth": .double(label.size.width), "textHeight": .double(label.size.height),
            "height": .double(height),
        ])
    }
}

enum PeerInfoEditActionRecords {
    static func addBackground(_ values: inout LoomRecord, viewType: PeerInfoViewType) {
        let corners: PeerInfoRowCorners
        if case let .modern(position, _) = viewType {
            corners = position.corners
        } else {
            corners = viewType.corners
        }
        let radius = Double(PeerInfoCardAppearance.cardLayout.cornerRadius)
        values["bgTop"] = .double(corners.contains(.topLeft) ? radius : 0)
        values["bgBottom"] = .double(corners.contains(.bottomLeft) ? radius : 0)
    }

    private static func withBackground(_ record: Value, viewType: PeerInfoViewType) -> Value {
        guard case var .record(values) = record else { return record }
        addBackground(&values, viewType: viewType)
        return .record(values)
    }

    static func cards(_ cards: [PeerInfoEditCard], models: [PeerInfoRowItem], peerText: PeerInfoEditPeerText, namespace: String = "", images: inout [String: CGImage]) -> [Int: [Value]] {
        var result: [Int: [Value]] = [:]
        for (index, card) in cards.enumerated() {
            guard let range = card.rowRange else { continue }
            result[index] = records(models, range: range, peerText: peerText, namespace: namespace, images: &images)
        }
        peerText.finishActionRows()
        return result
    }

    static func records(_ models: [PeerInfoRowItem], range: Range<Int>, peerText: PeerInfoEditPeerText, namespace: String = "", images: inout [String: CGImage]) -> [Value] {
        range.compactMap { index -> Value? in
            guard models.indices.contains(index) else { return nil }
            let model = models[index]
            if model.viewType == .separator {
                return .record(["id": .string("a\(index)"), "kind": "gap", "index": .int(index), "height": .double(Double(model.height))])
            }
            if let record = PeerInfoEditPeerRows.record(model, index: index, text: peerText) {
                return withBackground(record, viewType: model.viewType)
            }
            if let footer = model as? PeerInfoEditFooterItem {
                return footer.record(index: index, text: peerText)
            }
            if let row = model as? PeerInfoActionRowItem {
                return withBackground(actionRecord(row, index: index, peerText: peerText, namespace: namespace, images: &images), viewType: row.viewType)
            }
            return .record(["id": .string("a\(index)"), "kind": "gap", "index": .int(index), "height": .double(Double(model.height))])
        }
    }

    static func image(_ name: String, _ image: CGImage, x: CGFloat, y: CGFloat, images: inout [String: CGImage], size: NSSize? = nil, drawnFlipped: Bool = false) -> Value {
        let key = PeerInfoLoomActionImages.prefix + "edit:" + name
        images[key] = drawnFlipped ? PeerInfoLoomRowsImages.upright(image) ?? image : image
        let size = size ?? image.backingSize
        return .record(["image": .string(key), "x": .double(Double(x)), "y": .double(Double(y)),
                        "width": .double(Double(size.width)), "height": .double(Double(size.height))])
    }

    static func height(for row: PeerInfoActionRowItem) -> CGFloat {
        let title = TextSystem.shapeAttributedText(PeerInfoActionText.titleSource(row), maxWidth: max(1, row.nameWidth), alignment: .natural, lineLimit: 1)
        return row.height(usingTitleHeight: title?.size.height ?? 0)
    }

    private static func actionRecord(_ row: PeerInfoActionRowItem, index: Int, peerText: PeerInfoEditPeerText, namespace: String, images: inout [String: CGImage]) -> Value {
        let width = row.blockWidth
        let source = PeerInfoActionText.titleSource(row)
        let title = peerText.action(.title, index: index, source: source, width: row.nameWidth)
        let height = row.height(usingTitleHeight: title.size.height)
        let inner = row.viewType.innerInset
        var textX = inner.left
        var values: LoomRecord = ["id": .string("a\(index)"), "kind": "action", "index": .int(index), "height": .double(Double(height))]
        if let icon = row.icon {
            let size = icon.systemSize
            values["icon"] = image(namespace + "\(index):icon", icon, x: inner.left, y: round((height - size.height) / 2), images: &images, size: size, drawnFlipped: true)
            textX += size.width + 10
        }
        let titleY = inner.top - 1
        values["title"] = title.record(x: textX, y: titleY)
        if let after = row.afterNameImage {
            values["afterName"] = image(namespace + "\(index):after", after, x: textX + title.size.width + 8, y: titleY, images: &images, size: after.systemSize, drawnFlipped: true)
        }
        let grayText = row.customTheme?.grayTextColor ?? theme.colors.grayText
        var nextSize: NSSize? = nil
        var nextImage: CGImage? = nil
        var value: String? = nil
        switch row.type {
        case .next:
            nextImage = TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(grayText.withAlphaComponent(0.5))
        case let .nextContext(text):
            value = text
            nextImage = TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(grayText.withAlphaComponent(0.5))
        case let .context(text):
            value = text
        case let .imageContext(image, text):
            value = text
            nextImage = image
        default:
            break
        }
        if let nextImage {
            nextSize = nextImage.backingSize
        }
        let nextInset: CGFloat = nextSize.map { $0.width + 6 } ?? 0
        if let value, !value.isEmpty {
            let source = NSAttributedString.initialize(string: value, color: grayText, font: .normal(.title))
            let layout = peerText.action(.value, index: index, source: source,
                                         width: width - title.size.width - inner.right - row.inset.left - 10)
            var y = round((height - layout.size.height) / 2)
            if nextSize != nil {
                y -= 1
            }
            if layout.size.width > 0 {
                let x = width - inner.right - layout.size.width - nextInset
                let color = row.customTheme?.backgroundColor ?? theme.colors.background
                let background = x < textX + title.size.width && color.alphaComponent > 0
                    ? PeerInfoActionText.valueBackgroundName(color) : nil
                values["value"] = layout.record(x: x, y: y, background: background)
            }
        }
        if let nextImage, let nextSize {
            var next = image(namespace + "\(index):next", nextImage, x: width - inner.right - nextSize.width, y: round((height - nextSize.height) / 2) - 1, images: &images)
            if case var .record(record) = next {
                record["alpha"] = .double(row.enabled ? 1 : 0.7)
                next = .record(record)
            }
            values["next"] = next
        }
        if case let .badge(badgeText, color) = row.type {
            let source = NSAttributedString.initialize(string: badgeText, color: color.lightness > 0.8 ? .black : .white, font: .medium(.short))
            let layout = peerText.action(.badge, index: index, source: source, width: .greatestFiniteMagnitude, badgeFill: color)
            values["badge"] = layout.record(x: width - inner.right - layout.size.width, y: round((height - layout.size.height) / 2) - 1)
        }
        switch row.type {
        case let .switchable(on):
            values["toggle"] = .record([
                "on": .bool(on), "enabled": .bool(row.enabled),
                "x": .double(Double(width - inner.right - SwitchView.preferredSize.width)),
                "y": .double(Double(round((height - SwitchView.preferredSize.height) / 2) - 1)),
            ])
        case .loading:
            values["loading"] = .record([
                "x": .double(Double(width - inner.right - 20)),
                "y": .double(Double(round((height - 20) / 2) - 1)),
            ])
        default:
            break
        }
        if case let .modern(position, _) = row.viewType, position.border {
            values["border"] = .record([
                "x": .double(Double(textX)), "y": .double(Double(height - .borderSize)),
                "w": .double(Double(max(0, width - textX - inner.right))), "h": .double(Double(CGFloat.borderSize)),
                "color": .string(PeerInfoLoomRowsItem.hex(row.customTheme?.borderColor ?? theme.colors.border)),
            ])
        }
        let radius = Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)
        values["topRadius"] = .double(row.cardCorners.contains(.topLeft) ? radius : 0)
        values["bottomRadius"] = .double(row.cardCorners.contains(.bottomLeft) ? radius : 0)
        values["label"] = .string(row.accessibilityLabel ?? source.string)
        if let value = row.accessibilityValue {
            values["accessibilityValue"] = .string(value)
        }
        values["pressColor"] = .string(row.customTheme == nil ? "highlight" : "clear")
        return .record(values)
    }
}
