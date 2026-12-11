import Cocoa
import CoreText
import InlineStickerLayer
import LocalAnimations
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import Localization
import HiddenChatHooks
import InputDataUI
import TGUIKit
import TelegramCore
import SwiftSignalKit
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

final class LeftSidebarImages: LoomImageSource {
    static let prefix = "sidebar.folders:"
    let titles = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    private weak var context: (any AccountContextProtocol)?
    private let fallback: LoomImageSource?
    private var images: [String: CGImage] = [:]
    private var titleIDs: Set<String> = []
    private var stickers: [String: (item: InlineStickerItem, color: NSColor)] = [:]
    private var generation = 0
    private var dropTitles: [String: (NSAttributedString, LoomHostTextLayout, CGFloat)] = [:]
    private var dropArtwork: [String: SidebarFolderDropArtwork] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func begin() -> Set<String> {
        generation += 1
        images.removeAll()
        stickers.removeAll()
        dropTitles.removeAll()
        dropArtwork.removeAll()
        let previous = titleIDs
        titleIDs.removeAll()
        return previous
    }

    func finish(previousTitles: Set<String>) {
        for removed in previousTitles.subtracting(titleIDs) {
            titles.unregister(removed)
        }
    }

    func putDropTitle(_ id: String, drawable: NSAttributedString, layout: LoomHostTextLayout, width: CGFloat) {
        dropTitles[id] = (drawable, layout, width)
    }

    func putDropArtwork(_ id: String, selected: Bool, icons: @escaping () -> (CGImage, CGImage, CGImage), badge: CGImage?) {
        guard let (drawable, layout, width) = dropTitles[id] else { return }
        dropArtwork["folder." + id] = SidebarFolderDropArtwork(selected: selected, icons: icons, badge: badge, drawable: drawable,
                                                             layout: layout, width: width, alternateColor: selected ? theme.colors.text : theme.colors.accent)
    }

    func folderDropAppearance(_ id: String, snapshots: () -> [CGImage?]) -> SidebarFolderDropAppearance? {
        guard let artwork = dropArtwork[id] else { return nil }
        let images = artwork.images(title: {
            let images = snapshots()
            return images.count == 3 ? images[2] : nil
        })
        guard images.count == 3 else { return nil }
        return (artwork, artwork.selected, { images })
    }

    func putTitle(_ id: String, _ title: LoomHostTextLayout) -> Value {
        titleIDs.insert(id)
        let generation = titles.register(id, title.withFixedColors())
        return .list([.record(["text": .string(title.string as String), "host": .string(id), "gen": .int(Int(generation))])])
    }

    func putSticker(_ id: String, item: InlineStickerItem, color: NSColor) -> String {
        let name = Self.prefix + id + ":\(context?.isLite(.emoji) == true)"
        stickers[name] = (item, color)
        return name
    }

    func put(_ key: String, _ image: CGImage) -> String {
        let name = LeftSidebarImages.prefix + "\(generation):" + key
        images[name] = image
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(LeftSidebarImages.prefix) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(LeftSidebarImages.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(images[name], false)
        return nil
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.prefix) else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        guard let context, let sticker = stickers[id], case let .attribute(emoji) = sticker.item.source else { return nil }
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                          emoji: emoji, size: size, playPolicy: sticker.item.playPolicy ?? .loop, textColor: sticker.color)
        return LeftSidebarStickerMedia(layer, context: context)
    }
}

private final class LeftSidebarStickerMedia: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?

    var layer: CALayer { sticker }

    init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
        self.sticker = sticker
        self.context = context
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
        if view == nil {
            sticker.isPlayable = false
        }
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) == false && sticker.superview?.window?.isKeyWindow == true
    }
}

enum LeftSidebarLoom {
    static func title(_ text: NSAttributedString, width: CGFloat, color: NSColor, id: String, animated: Bool,
                      images: LeftSidebarImages) -> (size: CGSize, spans: Value?) {
        let drawable = NSMutableAttributedString(attributedString: text)
        var stickers: [(range: NSRange, item: InlineStickerItem)] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: text.range) { value, range, _ in
            guard let item = value as? InlineStickerItem else { return }
            stickers.append((range, item))
            drawable.addAttributes([TextInputAttributes.embedded: range.location, .foregroundColor: NSColor.clear], range: range)
        }
        let shape = TextSystem.shapeAttributedParagraph(drawable, width: width)
        let lines = shape.lines.map(\.line)
        let origins = shape.lines.map { line in
            let offset = CTLineGetPenOffsetForFlush(line.line, 0.5, Double(shape.size.width))
            return CGPoint(x: line.frame.minX + offset, y: line.frame.minY)
        }
        func layout(emojis: [(range: NSRange, id: String, rect: CGRect)] = []) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: lines, origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                               string: drawable, paletteIdentity: 0, supported: true, emojis: emojis)
        }
        guard let base = layout() else { return (shape.size, nil) }
        let emojis: [(range: NSRange, id: String, rect: CGRect)] = stickers.compactMap { range, item in
            guard case let .attribute(emoji) = item.source,
                  let rect = base.embeddedRect(for: range), rect.width > 10 else { return nil }
            let key = "\(id):\(range.location):\(emoji.fileId):\(animated):\(color.argb)"
            return (range, images.putSticker(key, item: item, color: color), rect)
        }
        let title = emojis.isEmpty ? base : (layout(emojis: emojis) ?? base)
        images.putDropTitle(id, drawable: drawable, layout: title, width: width)
        return (shape.size, images.putTitle(id, title))
    }

    static func badge(count: Int, accent: Bool) -> CGImage {
        let attributedString = NSAttributedString.initialize(string: "\(count.prettyNumber)", color: theme.colors.underSelectedColor, font: .medium(.short))
        let textLayout = TextNode.layoutText(maybeNode: nil, attributedString, nil, 1, .start, NSMakeSize(CGFloat.greatestFiniteMagnitude, CGFloat.greatestFiniteMagnitude), nil, false, .center)
        var size = NSMakeSize(textLayout.0.size.width + 8, textLayout.0.size.height + 5)
        size = NSMakeSize(max(size.height, size.width), size.height)
        return generateImage(size, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.setFillColor(accent ? theme.colors.accent.cgColor : theme.colors.grayIcon.cgColor)
            ctx.round(size, floorToScreenPixels(size.height / 2.0))
            ctx.fill(rect)
            let focus = rect.focus(textLayout.0.size)
            textLayout.1.draw(focus.offsetBy(dx: 0, dy: -1), in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .white)
        })!
    }

    static func cutout(_ icon: CGImage, badge: CGImage) -> CGImage {
        generateImage(icon.systemSize, contextGenerator: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.draw(icon, in: rect.focus(icon.systemSize))
            ctx.clip(to: NSMakeRect(rect.width - floorToScreenPixels(badge.systemSize.width / 2) - 6, rect.height - badge.systemSize.height + 3, badge.systemSize.width + 4, badge.systemSize.height + 4), mask: badge)
            ctx.clear(rect)
        })!
    }

    static func row(_ entry: LeftSibarBarEntry, width: CGFloat, context: any AccountContextProtocol, environment: SidebarUIEnvironment, images: LeftSidebarImages) -> (value: Value, height: CGFloat) {
        guard case let .folder(_, selected, folder, unreadCount, hasUnmutedUnread) = entry else { return (.null, 0) }
        var icon = FolderIcon(folder).icon(for: selected ? .sidebarActive : .sidebar, image: environment.folderImage)
        var badgeImage: CGImage?
        if unreadCount > 0 {
            let badge = LeftSidebarLoom.badge(count: unreadCount, accent: selected || hasUnmutedUnread)
            icon = cutout(icon, badge: badge)
            badgeImage = badge
        }
        let id = "\(folder.sidebarId)"
        let color = selected ? theme.colors.accent : theme.colors.text
        let attr = NSMutableAttributedString()
        attr.append(string: folder.title, color: color, font: .medium(10))
        environment.applyInlineStickers(to: attr, entities: folder.entities, isPremium: context.isPremium, animated: folder.enableAnimations)
        let (textSize, spans) = title(attr, width: max(1, width - 10), color: color, id: id, animated: folder.enableAnimations, images: images)
        let neutralColor = theme.colors.text.withAlphaComponent(0.95)
        images.putDropArtwork(id, selected: selected, icons: { [weak environment, badgeImage, icon] in
            func masked(_ icon: CGImage) -> CGImage { badgeImage.map { cutout(icon, badge: $0) } ?? icon }
            guard let environment else { return (icon, icon, icon) }
            let folderIcon = FolderIcon(folder)
            let idleIcon = masked(folderIcon.icon(for: .sidebar, image: environment.folderImage))
            let accentIcon = masked(folderIcon.icon(for: .sidebarActive, image: environment.folderImage))
            let neutralIcon = masked(environment.folderImage(folderIcon.emoticon.iconName).precomposed(neutralColor))
            return (idleIcon, accentIcon, neutralIcon)
        }, badge: badgeImage)
        let iconSize = icon.systemSize
        let ix = ((width - iconSize.width) / 2).rounded()
        let badgeSize = badgeImage?.systemSize ?? .zero
        let height = 32 + 8 + 8 + textSize.height + 4
        var label = folder.title
        if unreadCount > 0 {
            label += "\n" + L.voiceOver.chatUnreadMessages(unreadCount)
        }
        var fields: [String: Value] = [:]
        let pairs: [(String, Value)] = [
            ("id", .string(id)),
            ("spans", spans ?? ChatListFiltersLoomLibrary.spans(folder.title, folder.entities)),
            ("selected", .bool(selected)),
            ("icon", .string(images.put("icon:" + id, icon))),
            ("iw", .double(Double(iconSize.width))),
            ("ih", .double(Double(iconSize.height))),
            ("ix", .double(Double(ix))),
            ("tw", .double(Double(textSize.width))),
            ("th", .double(Double(textSize.height))),
            ("tx", .double(Double(((width - textSize.width) / 2).rounded()))),
            ("badge", .string(badgeImage.map { images.put("badge:" + id, $0) } ?? "")),
            ("bw", .double(Double(badgeSize.width))),
            ("bh", .double(Double(badgeSize.height))),
            ("bx", .double(Double(ix + iconSize.width - floorToScreenPixels(badgeSize.width / 2) - 4))),
            ("h", .double(Double(height))),
            ("label", .string(label)),
            ("value", .string(selected ? L.voiceOver.commonSelected : "")),
        ]
        for (key, item) in pairs {
            fields[key] = item
        }
        let value: Value = .record(LoomRecord(fields))
        return (value, height)
    }

    static func allMuted(_ id: Int32, context: any AccountContextProtocol) -> Signal<Bool, NoError> {
        return context.engine.peers.currentChatListFilters()
        |> take(1)
        |> mapToSignal { filters -> Signal<Bool, NoError> in
            guard let filter = filters.first(where: { $0.sidebarId == id }), case let .filter(_, _, _, data) = filter else {
                return .single(false)
            }
            let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
            return context.engine.data.get(
                EngineDataList(data.includePeers.peers.filter { visibility.allowsActivity(from: $0) }.map(TelegramEngine.EngineData.Item.Peer.NotificationSettings.init(id:)))
            )
            |> map { list -> Bool in
                for item in list {
                    switch item.muteState {
                    case .default, .unmuted:
                        return false
                    default:
                        break
                    }
                }
                return true
            }
        }
    }
}

final class LeftSidebarSession {
    weak var view: LeftSidebarView?
    var entries: [LeftSibarBarEntry] = []
    var lo = 0
    var select: ((ChatListFilter) -> Void)?
    var menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])?
    var move: ((Int, Int) -> Void)?

    func folderDropTargets(in view: LoomView) -> [(ChatListFilter, String, [String])] {
        let badges = Set(view.elements(where: { $0.style.id.hasPrefix("folder.badge.") }).map(\.style.id))
        return entries.compactMap { entry -> (ChatListFilter, String, [String])? in
            guard case let .folder(_, _, filter, unreadCount, _) = entry else { return nil }
            let id = String(entry.stableId)
            let badge = "folder.badge." + id
            return (filter, "folder." + id, ["folder.icon." + id, unreadCount > 0 && badges.contains(badge) ? badge : "", "folder.title." + id])
        }
    }

    func selectedFolderFrame(rows: [Value], in view: LoomView) -> (ChatListFilter, NSRect)? {
        guard let scroll = view.element(id: "folders.list") else { return nil }
        var y = view.renderedFrame(scroll).minY - scroll.scrollOffset.y
        for row in rows {
            guard case let .record(record) = row, let height = record["h"]?.asDouble else { continue }
            if record["selected"]?.isTruthy == true, let found = entry(record["id"]) {
                return (found.filter, view.convert(NSRect(x: 0, y: y, width: view.bounds.width, height: CGFloat(height)), to: nil))
            }
            y += CGFloat(height)
        }
        return nil
    }

    func entry(_ id: Value?) -> (filter: ChatListFilter, selected: Bool, unreadCount: Int)? {
        guard let id = id.flatMap({ Int32($0.text) }) else { return nil }
        for entry in entries {
            if case let .folder(_, selected, filter, unreadCount, _) = entry, filter.sidebarId == id {
                return (filter, selected, unreadCount)
            }
        }
        return nil
    }

    static func libraries(_ session: LeftSidebarSession, context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.foldersSidebar])
        libraries.implementAction("foldersSidebar.select") { [weak session] args, _ in
            guard let session, let found = session.entry(args.first) else { return }
            if !found.selected {
                Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: found.filter == .allChats ? .allChats : .custom, via: .click))
            }
            session.select?(found.filter)
        }
        libraries.implementAction("foldersSidebar.menu") { [weak session] args, _ in
            guard let session, let found = session.entry(args.first), let event = session.view?.loomView?.menuEvent else { return }
            _ = (LeftSidebarLoom.allMuted(found.filter.sidebarId, context: context) |> deliverOnMainQueue).start(next: { [weak session] allMuted in
                guard let session, let view = session.view, let items = session.menuItems?(found.filter, found.unreadCount, allMuted), !items.isEmpty else { return }
                ContextMenu.show(items: items, view: view, event: event)
            })
        }
        libraries.implementAction("foldersSidebar.move") { [weak session] args, _ in
            guard let session, args.count == 2, let from = args[0].asInt, let to = args[1].asInt, from != to else { return }
            session.move?(from, to)
        }
        return libraries
    }
}
