import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import ShortPeerRow
import TelegramCore
import TelegramTheme
import TGUIKit

final class ChatHeaderTitleSlot: View {
    override init() {
        super.init(frame: .zero)
        isEventLess = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { nil }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

final class ChatHeaderTitleMeasure {
    private(set) var string: NSAttributedString?
    private var measured: NSSize?
    private var attributed: CGFloat?

    var hasString: Bool {
        string != nil
    }

    func update(_ value: NSAttributedString?) {
        if let string, let value, string.isEqual(to: value) {
            return
        }
        if string == nil, value == nil {
            return
        }
        string = value
        measured = nil
        attributed = nil
    }

    private var size: NSSize {
        if let measured {
            return measured
        }
        guard let string else { return .zero }
        let layout = TextViewLayout(string, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
        layout.measure(width: .greatestFiniteMagnitude)
        measured = layout.layoutSize
        return layout.layoutSize
    }

    var width: CGFloat {
        size.width
    }

    var height: CGFloat {
        size.height
    }

    var attributedWidth: CGFloat {
        if let attributed {
            return attributed
        }
        let value = string?.size().width ?? 0
        attributed = value
        return value
    }
}

struct ChatHeaderTitleCompanion: Equatable {
    let peerId: PeerId
    let cut: Bool
    let x: CGFloat
}

final class ChatHeaderTitleImages: LoomImageSource {
    static let cutPrefix = "chatHeaderTitleCut:"
    let cluster = ChatHeaderClusterImages()
    let avatars: LoomPeerAvatars
    let parts: ChatHeaderTitlePartsImages

    init(account: Account) {
        self.parts = ChatHeaderTitlePartsImages(account: account)
        self.avatars = LoomPeerAvatars(account: account, fallback: nil, placeholderFont: { _ in .avatar(12) })
    }

    static func name(_ companion: ChatHeaderTitleCompanion) -> String {
        companion.cut ? cutPrefix + String(companion.peerId.toInt64()) : LoomPeerAvatars.name(companion.peerId)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatHeaderTitleImages.cutPrefix) || cluster.handles(name) || parts.handles(name) || avatars.handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if cluster.handles(name) {
            return cluster.loadImage(name, size: size, scale: scale, update: update)
        }
        if parts.handles(name) {
            return parts.loadImage(name, size: size, scale: scale, update: update)
        }
        guard name.hasPrefix(ChatHeaderTitleImages.cutPrefix) else {
            return avatars.loadImage(name, size: size, scale: scale, update: update)
        }
        let peer = LoomPeerAvatars.name(PeerId(Int64(name.dropFirst(ChatHeaderTitleImages.cutPrefix.count)) ?? 0))
        return avatars.loadImage(peer, size: size, scale: scale) { image, animated in
            update(image.map { ChatHeaderTitleImages.cut($0, size: size, scale: scale) }, animated)
        }
    }

    static func cut(_ image: CGImage, size: CGSize, scale: CGFloat) -> CGImage {
        let hole = CGRect(x: ChatHeaderTitleLoomView.companionOffset - 2, y: -2, width: size.width + 4, height: size.height + 4)
        return generateImage(size, scale: scale, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.draw(image, in: CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fillEllipse(in: hole)
        }) ?? image
    }
}

struct ChatHeaderTitleLoomState: Equatable {
    var title: String = ""
    var titleColor: NSColor = .black
    var status: String = ""
    var statusColor: NSColor = .gray
    var dots: Int = 0
    var statusShown = false
    var shimmer = false
    var baseX: CGFloat = 0
    var titleX: CGFloat = 0
    var titleY: CGFloat = 0
    var statusY: CGFloat = 0
    var avatar: CGFloat = 32
    var topic = false
    var left: NSSize = .zero
    var leftY: CGFloat = 0
    var lock: CGImage?
    var lockX: CGFloat = 0
    var lockY: CGFloat = 0
    var right: NSSize = .zero
    var rightInset: CGFloat = 0
    var activities: NSSize = .zero
    var activitiesY: CGFloat = 0
    var companions: [ChatHeaderTitleCompanion] = []
    var act: Value = ChatHeaderTitleParts.emptyActivity
    var av: Value = ChatHeaderTitleParts.hostedAvatar
    var mark: Value = ChatHeaderTitleParts.emptyMark
    var topicIcon: Value = ChatHeaderTitleParts.emptyTopic
}

final class ChatHeaderTitleLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.title" }

    static let companionOffset: CGFloat = 17

    private(set) lazy var avatarSlot = ChatHeaderTitleSlot()
    private(set) lazy var topicSlot = ChatHeaderTitleSlot()
    private(set) lazy var leftSlot = ChatHeaderTitleSlot()
    private(set) lazy var rightSlot = ChatHeaderTitleSlot()
    private(set) lazy var activitiesSlot = ChatHeaderTitleSlot()

    private var current: ChatHeaderTitleLoomState?
    private var colors: [(NSColor, String)] = []
    private var partsInstalled = false
    var drawsAvatar = false
    var statusPeer: Peer?
    var ringShown: Bool?
    private(set) var storyLoading = false

    func setStoryLoading(_ loading: Bool) {
        guard loading != storyLoading else { return }
        storyLoading = loading
        if let current {
            push(record(current))
        }
    }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderTitleImages(account: chatInteraction.interactionContext.account)
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        .record(["title": .string(""), "status": .list([]), "statusShown": .bool(false), "companions": .list([]), "act": ChatHeaderTitleParts.emptyActivity, "av": ChatHeaderTitleParts.hostedAvatar, "mark": ChatHeaderTitleParts.emptyMark, "topicIcon": ChatHeaderTitleParts.emptyTopic])
    }

    func updateCompanions(_ peers: [Peer]) {
        (images as? ChatHeaderTitleImages)?.avatars.update(peers)
    }

    static func companions(_ peers: [PeerId], avatarX: CGFloat) -> [ChatHeaderTitleCompanion] {
        peers.enumerated().map { index, peerId in
            ChatHeaderTitleCompanion(peerId: peerId, cut: index < peers.count - 1, x: avatarX + companionOffset * CGFloat(index + 1))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        switch element.style.image {
        case "title:avatar": return ChatPinnedNativeView(avatarSlot)
        case "title:topic": return ChatPinnedNativeView(topicSlot)
        case "title:left": return ChatPinnedNativeView(leftSlot)
        case "title:right": return ChatPinnedNativeView(rightSlot)
        case "title:activities": return ChatPinnedNativeView(activitiesSlot)
        default: return nil
        }
    }

    private func hex(_ color: NSColor) -> String {
        if let found = colors.first(where: { $0.0 === color || $0.0 == color }) {
            return found.1
        }
        let value = color.loomSRGBHex
        colors.append((color, value))
        if colors.count > 8 {
            colors.removeFirst()
        }
        return value
    }

    func update(_ state: ChatHeaderTitleLoomState) {
        guard state != current else { return }
        if !partsInstalled {
            partsInstalled = true
            installParts()
        }
        current = state
        push(record(state))
    }

    private func record(_ state: ChatHeaderTitleLoomState) -> Value {
        let statusColor = hex(state.statusColor)
        var spans: [Value] = [.record(["text": .string(state.status), "color": .string(statusColor)])]
        if state.dots > 0 {
            spans.append(.record(["text": .string(String(repeating: ".", count: state.dots)), "color": .string(statusColor)]))
            if state.dots < 3 {
                spans.append(.record(["text": .string(String(repeating: ".", count: 3 - state.dots)), "color": .string("clear")]))
            }
        }
        var lockName = ""
        if let lock = state.lock {
            lockName = (images as? ChatHeaderTitleImages)?.cluster.names([ChatHeaderClusterButton(id: "lock", image: lock, label: "", value: "")]).first ?? ""
        }
        let lockSize = state.lock?.backingSize ?? .zero
        return .record([
            "title": .string(state.title),
            "titleColor": .string(hex(state.titleColor)),
            "titleX": .double(Double(state.titleX)),
            "titleY": .double(Double(state.titleY)),
            "status": .list(spans),
            "statusShown": .bool(state.statusShown),
            "statusY": .double(Double(state.statusY)),
            "shimmer": .bool(state.shimmer),
            "baseX": .double(Double(state.baseX)),
            "avatarW": .double(Double(state.avatar)),
            "avatarH": .double(Double(state.avatar)),
            "avatarY": .double(Double((40 - state.avatar) / 2)),
            "topic": .bool(state.topic),
            "leftW": .double(Double(state.left.width)),
            "leftH": .double(Double(state.left.height)),
            "leftY": .double(Double(state.leftY)),
            "lock": .string(lockName),
            "lockX": .double(Double(state.lockX)),
            "lockY": .double(Double(state.lockY)),
            "lockW": .double(Double(lockSize.width)),
            "lockH": .double(Double(lockSize.height)),
            "rightW": .double(Double(state.right.width)),
            "rightH": .double(Double(state.right.height)),
            "rightInset": .double(Double(state.rightInset)),
            "activitiesW": .double(Double(state.activities.width)),
            "activitiesH": .double(Double(state.activities.height)),
            "activitiesY": .double(Double(state.activitiesY)),
            "act": state.act,
            "av": loadingParts(state.av),
            "mark": state.mark,
            "topicIcon": state.topicIcon,
            "companions": .list(state.companions.map { companion in
                .record([
                    "key": .string(String(companion.peerId.toInt64())),
                    "id": .string("companion:" + String(companion.peerId.toInt64())),
                    "name": .string(ChatHeaderTitleImages.name(companion)),
                    "x": .double(Double(companion.x)),
                ])
            }),
        ])
    }
}
