import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

enum ChatScreenMonoforum {
    static let iconSize: CGFloat = 30
    static let titleWidth: CGFloat = 70
    static let fadeHeight: CGFloat = 16

    static func unreadBadge(count: Int, muted: Bool) -> CGImage {
        let textColor: NSColor = muted && !theme.colors.parent.isMonochrome ? .white : theme.colors.underSelectedColor
        let attributedString = NSAttributedString.initialize(string: "\(count.prettyNumber)", color: textColor, font: .medium(.short))
        let textLayout = TextNode.layoutText(maybeNode: nil, attributedString, nil, 1, .start, NSMakeSize(CGFloat.greatestFiniteMagnitude, CGFloat.greatestFiniteMagnitude), nil, false, .center)
        var size = NSMakeSize(textLayout.0.size.width + 8, textLayout.0.size.height + 5)
        size = NSMakeSize(max(size.height, size.width), size.height)
        return generateImage(size, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.setFillColor(theme.colors.background.cgColor)
            let outerPath = CGMutablePath()
            outerPath.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
            outerPath.closeSubpath()
            ctx.addPath(outerPath)
            ctx.fillPath()
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            ctx.setFillColor(muted ? theme.colors.text.cgColor : theme.colors.accentIcon.cgColor)
            let innerPath = CGMutablePath()
            innerPath.addRoundedRect(in: insetRect, cornerWidth: insetRect.height / 2, cornerHeight: insetRect.height / 2)
            innerPath.closeSubpath()
            ctx.addPath(innerPath)
            ctx.fillPath()
            let focus = rect.focus(textLayout.0.size)
            textLayout.1.draw(focus.offsetBy(dx: 0, dy: -1), in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .white)
        })!
    }

    static func stateBadge(pinned: Bool, closed: Bool) -> CGImage {
        var icons: [CGImage] = []
        if pinned {
            icons.append(TelegramThemeHooks.shared.image(.iconMonoforumPin).precomposed(theme.colors.background, flipVertical: true))
        }
        if closed {
            icons.append(TelegramThemeHooks.shared.image(.iconMonoforumLock).precomposed(theme.colors.background, flipVertical: true))
        }
        let spacing: CGFloat = 1
        let paddingHorizontal: CGFloat = 4
        let paddingVertical: CGFloat = 2
        let iconHeight = icons.map { $0.backingSize.height }.max() ?? 0
        let totalWidth = icons.map { $0.backingSize.width }.reduce(0, +) + CGFloat(max(0, icons.count - 1)) * spacing
        let badgeSize = NSSize(width: totalWidth + paddingHorizontal * 2, height: iconHeight + paddingVertical * 2 + 2)
        return generateImage(badgeSize, rotatedContext: { size, ctx in
            let rect = NSMakeRect(0, 0, size.width, size.height)
            ctx.clear(rect)
            ctx.setFillColor(theme.colors.background.cgColor)
            let outerPath = CGMutablePath()
            outerPath.addRoundedRect(in: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2)
            outerPath.closeSubpath()
            ctx.addPath(outerPath)
            ctx.fillPath()
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            ctx.setFillColor(theme.colors.badgeMuted.cgColor)
            let innerPath = CGMutablePath()
            innerPath.addRoundedRect(in: insetRect, cornerWidth: insetRect.height / 2, cornerHeight: insetRect.height / 2)
            innerPath.closeSubpath()
            ctx.addPath(innerPath)
            ctx.fillPath()
            var x = paddingHorizontal
            for (index, icon) in icons.enumerated() {
                let y = (size.height - icon.backingSize.height) / 2
                ctx.draw(icon, in: NSRect(x: x, y: y, width: icon.backingSize.width, height: icon.backingSize.height))
                x += icon.backingSize.width
                if index < icons.count - 1 {
                    x += spacing
                }
            }
        })!
    }

    static func pinnedRange(_ items: [MonoforumItem]) -> (lo: Int, hi: Int, pinned: [Int64]) {
        var location: Int?
        var length = 1
        var pinned: [Int64] = []
        for (i, item) in items.enumerated() where item.pinnedIndex != nil {
            pinned.append(item.uniqueId)
            if location == nil {
                location = i + 1
            } else {
                length += 1
            }
        }
        guard let location else { return (0, 0, []) }
        return (location, location + length, pinned)
    }

    static func moved(_ pinned: [Int64], lo: Int, from: Int, to: Int) -> [Int64]? {
        let from = from - lo
        let to = to - lo
        guard from >= 0, from < pinned.count, to >= 0, to < pinned.count else { return nil }
        var pinned = pinned
        pinned.move(at: from, to: to)
        return pinned
    }

    static func column(items: [MonoforumItem], selected: Int64?, chatInteraction: ChatInteraction, size: NSSize, images: ChatScreenMonoforumImages, existing: [String: LoomNativeControl]) -> (record: [String: Value], controls: [String: LoomNativeControl], range: (lo: Int, hi: Int, pinned: [Int64])) {
        let context = chatInteraction.interactionContext
        let width = size.width

        var buttons: [ChatHeaderClusterButton] = []
        let toggle = TelegramThemeHooks.shared.image(.iconMonoforumToggle).precomposed(theme.colors.text)
        buttons.append(ChatHeaderClusterButton(id: "toggle", image: toggle, label: "", value: ""))

        var entries: [(item: MonoforumItem, selected: Bool, pinned: Bool)] = []
        if let user = chatInteraction.presentation.mainPeer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum), botInfo.flags.contains(.forumManagedByUser) {
            entries.append((.init(mode: .newChat), selected == nil || selected == Message.newTopicThreadId, false))
        } else {
            entries.append((.init(mode: .allChats), selected == nil, false))
        }
        for item in items {
            entries.append((item, item.uniqueId == selected, item.pinnedIndex != nil))
        }

        var rows: [[String: Value]] = []
        var controls: [String: LoomNativeControl] = [:]
        for (index, entry) in entries.enumerated() {
            let item = entry.item
            let title = TextViewLayout(.initialize(string: item.title, color: entry.selected ? theme.colors.accent : theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 2, truncationType: .middle, alignment: .center)
            title.measure(width: ChatScreenMonoforum.titleWidth)
            let titleSize = title.layoutSize
            let height = 14 + ChatScreenMonoforum.iconSize + titleSize.height
            var media = ""
            var icon = ""
            var iconSize = NSMakeSize(ChatScreenMonoforum.iconSize, ChatScreenMonoforum.iconSize)
            switch item.mediaItem(selected: entry.selected) {
            case let .topic(fileId)?:
                let info = item.item?.threadData?.info
                let file: TelegramMediaFile?
                if fileId == 0, let info {
                    file = ChatInterfaceHooks.shared.makeTopicIconFile(info.title, info.iconColor, item.uniqueId == 1)
                } else {
                    file = nil
                }
                let name = "mfv.topic.\(item.uniqueId).\(fileId).\(info?.iconColor ?? 0).\(info?.title.hashValue ?? 0)"
                media = name
                if let existing = existing[name] {
                    controls[name] = existing
                } else {
                    let view = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId == 0 ? item.uniqueId : fileId, file: file, emoji: ""), size: NSMakeSize(30, 30), playPolicy: .framesCount(1))
                    controls[name] = ChatScreenViewControl(view: view)
                }
            case let .avatar(peer)?:
                icon = images.avatar(peer)
            case let .image(image)?:
                let id = "image.\(index)"
                buttons.append(ChatHeaderClusterButton(id: id, image: image, label: "", value: ""))
                icon = id
                iconSize = image.backingSize
            case nil:
                break
            }
            var badge: CGImage?
            if let chatItem = item.item, let unread = chatItem.readCounters?.count, unread > 0 {
                badge = ChatScreenMonoforum.unreadBadge(count: Int(unread), muted: chatItem.isMuted)
            } else if entry.pinned || item.item?.threadData?.isClosed == true {
                badge = ChatScreenMonoforum.stateBadge(pinned: entry.pinned, closed: item.item?.threadData?.isClosed == true)
            }
            let badgeId = "badge.\(index)"
            if let badge {
                buttons.append(ChatHeaderClusterButton(id: badgeId, image: badge, label: "", value: ""))
            }
            let iconX = round((width - iconSize.width) / 2)
            let badgeSize = badge?.backingSize ?? .zero
            var value: [String] = []
            if entry.selected {
                value.append(L.voiceOver.commonSelected)
            }
            if let count = item.item?.readCounters?.count, count > 0 {
                value.append(count == 1 ? L.voiceOver.chatUnreadMessagesOne(Int(count)) : L.voiceOver.chatUnreadMessages(Int(count)))
            }
            if entry.pinned {
                value.append(L.voiceOver.commonPinned)
            }
            rows.append([
                "key": .string("\(item.mode.stableId)"),
                "index": .int(index),
                "h": .double(Double(height)),
                "media": .string(media),
                "icon": .string(icon),
                "iw": .double(Double(iconSize.width)),
                "ih": .double(Double(iconSize.height)),
                "ix": .double(Double(iconX)),
                "t": .string(item.title),
                "tw": .double(Double(titleSize.width)),
                "th": .double(Double(titleSize.height)),
                "tx": .double(Double(round((width - titleSize.width) / 2))),
                "badge": .string(badge == nil ? "" : badgeId),
                "bw": .double(Double(badgeSize.width)),
                "bh": .double(Double(badgeSize.height)),
                "bx": .double(Double(iconX + iconSize.width - floorToScreenPixels(System.backingScale, badgeSize.width / 2) - 4)),
                "selected": .bool(entry.selected),
                "label": .string(item.title),
                "value": .string(value.joined(separator: ", ")),
            ])
        }

        let names = images.icons.names(buttons)
        let byId = Dictionary(zip(buttons.map(\.id), names), uniquingKeysWith: { _, new in new })
        let rowValues: [Value] = rows.map { row in
            var row = row
            for key in ["icon", "badge"] {
                if case let .string(id)? = row[key], !id.isEmpty, let name = byId[id] {
                    row[key] = .string(name)
                }
            }
            return .record(LoomRecord(row))
        }

        let range = ChatScreenMonoforum.pinnedRange(items)
        let showToggle = (chatInteraction.presentation.mainPeer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) != true
        let record: [String: Value] = [
            "w": .double(Double(width)),
            "h": .double(Double(size.height)),
            "toggle": .string(byId["toggle"] ?? ""),
            "toggleW": .double(Double(toggle.backingSize.width)),
            "toggleH": .double(Double(toggle.backingSize.height)),
            "showToggle": .bool(showToggle),
            "rows": .list(rowValues),
            "movable": .list([.int(range.lo), .int(range.hi)]),
            "fade": .double(Double(ChatScreenMonoforumView.fade(size.height))),
        ]
        return (record, controls, range)
    }
}

final class ChatScreenMonoforumImages: LoomImageSource {
    static let avatarPrefix = "mfv.avatar."

    let icons = ChatHeaderClusterImages()
    private let account: Account
    private var peers: [Int64: EnginePeer] = [:]

    init(account: Account) {
        self.account = account
    }

    func avatar(_ peer: EnginePeer) -> String {
        let key = peer.id.toInt64()
        peers[key] = peer
        return ChatScreenMonoforumImages.avatarPrefix + String(key)
    }

    func handles(_ name: String) -> Bool {
        icons.handles(name) || name.hasPrefix(ChatScreenMonoforumImages.avatarPrefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if icons.handles(name) {
            return icons.loadImage(name, size: size, scale: scale, update: update)
        }
        guard let raw = Int64(name.dropFirst(ChatScreenMonoforumImages.avatarPrefix.count)), let peer = peers[raw]?._asPeer() else {
            update(nil, false)
            return nil
        }
        let side = ChatScreenMonoforum.iconSize
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        let disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: scale, font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue).start(next: { image, _ in
            update(image, false)
        })
        return LoomImageRequest(cancel: {
            disposable.dispose()
        })
    }
}
