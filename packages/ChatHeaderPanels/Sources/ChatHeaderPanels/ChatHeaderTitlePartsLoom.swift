import InputDataUI
import Foundation
import ChatCore
import InlineStickerLayer

import Colors; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TelegramMediaResources
import LoomCore
import LoomUI

final class ChatHeaderTitleLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.title" }
    private let left = HeaderMediaSlot(), right = HeaderMediaSlot()
    private var topic: LoomAnimatedEmoji?
    private var topicId: Int64?
    private var topicFades = 0
    private var ringShown: Bool?
    private(set) var drawsAvatar = false
    private(set) var statusPeer: Peer?
    private var published: LoomRecord?
    var leftStatusSize: CGSize? { (left.content as? PremiumStatusLayer)?.size }
    var rightStatusSize: CGSize? { (right.content as? PremiumStatusLayer)?.size }

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatHeaderTitlePartsImages(account: chatInteraction.interactionContext.account)
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        installParts()
        return .record(ChatHeaderTitleParts.empty)
    }

    func update(_ fields: LoomRecord) {
        var next = fields
        next["storyLoading"] = published?["storyLoading"] ?? .bool(false)
        guard published != next else { return }
        published = next
        push(.record(next))
    }

    private func setStoryLoading(_ loading: Bool) {
        guard var fields = published, fields["storyLoading"] != .bool(loading) else { return }
        fields["storyLoading"] = .bool(loading)
        published = fields
        push(.record(fields))
    }

    override func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        switch element.style.image {
        case "title:left": return left
        case "title:right": return right
        case let name where name.hasPrefix("title:topic:"): return topic
        default: return nil
        }
    }

    func updateStatus(_ peer: Peer?, animated: Bool) {
        let context = chatInteraction.interactionContext
        for slot in [left, right] {
            let badge = peer.flatMap {
                PremiumStatusLayer.layer($0, account: context.account, inlinePacksContext: context.inlinePacksContext,
                                         left: slot === left, isSelected: false, cached: slot.content as? PremiumStatusLayer, animated: animated)
            }
            badge?.visibilityView = document?.view
            slot.replace(badge)
        }
        statusPeer = right.content == nil ? nil : peer
    }

    func updateTopicIcon(_ id: Int64?, animated: Bool) {
        guard topicId != id else { return }
        topicFades += animated && topicId != nil && id != nil ? 1 : 0
        topicId = id
        let context = chatInteraction.interactionContext
        topic?.setPlayable(false)
        topic = id.map {
            LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                emoji: .init(fileId: $0, file: nil, emoji: ""), size: NSMakeSize(30, 30), playPolicy: .playCount(2)), respectsLiteMode: false)
        }
    }
}

enum ChatHeaderTitleParts {
    static var empty: LoomRecord {
        ["title": .string(""), "status": .string(""), "activityVisible": .bool(false), "companions": .list([]),
         "act": emptyActivity, "av": emptyAvatar, "mark": emptyMark, "topicIcon": emptyTopic]
    }

    static let emptyActivity: Value = .record(["on": .bool(false), "kind": .int(0)])
    static let emptyAvatar: Value = .record(["mode": .string("empty"), "live": .string(""), "liveOn": .bool(false)])
    static let emptyMark: Value = .record(["on": .bool(false), "image": .string("")])
    static let emptyTopic: Value = .record(["on": .bool(false), "image": .string("")])

    static func themeKey() -> String {
        String(UInt(bitPattern: ObjectIdentifier(theme).hashValue), radix: 36)
    }
}

enum ChatHeaderTitleStatusMark {
    static func image(_ peer: Peer) -> LoomPixelImage? {
        if peer.isVerified {
            return theme.icons[.verifyDialog]
        } else if peer.isScam {
            return theme.icons[.scam]
        } else if peer.isFake {
            return theme.icons[.fake]
        } else if peer.isPremium && peer.emojiStatus == nil {
            return theme.chat.premiumBadge(theme.colors.accent)
        }
        return nil
    }

    static func isStatic(_ peer: Peer) -> Bool {
        if peer.isFake || peer.isScam {
            return true
        }
        return peer.emojiStatus == nil
    }
}

struct ChatHeaderTitleAvatarSpec {
    let peer: Peer
    let representation: TelegramMediaImageRepresentation?
    let nameColor: PeerNameColor?
    let letters: [String]
    let disableForum: Bool

    var deleted: Bool {
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            return true
        }
        return false
    }

    var key: String {
        let photo = representation?.resource.id.stringRepresentation ?? "-"
        let color = nameColor.map { String(describing: $0) } ?? "-"
        return "\(peer.id.toInt64()):\(photo):\(letters.joined(separator: ",")):\(color):\(disableForum ? 1 : 0):\(deleted ? 1 : 0)"
    }

    static func plain(_ peer: Peer) -> ChatHeaderTitleAvatarSpec {
        ChatHeaderTitleAvatarSpec(peer: peer, representation: peer.smallProfileImage, nameColor: peer.namePeerColor, letters: peerDisplayLetters(peer), disableForum: true)
    }
}

enum ChatHeaderTitleAvatarSource {
    case peer(ChatHeaderTitleAvatarSpec)
    case icon(String)
}

final class ChatHeaderTitlePartsImages: LoomImageSource {
    let companions: any LoomPeerAvatarSource
    static let prefix = "chatHeaderPart:"
    private let account: Account
    private var images: [String: LoomPixelImage] = [:]
    private var topics: [String: TelegramMediaFile] = [:]
    private var avatars: [String: ChatHeaderTitleAvatarSpec] = [:]

    init(account: Account) {
        self.account = account
        companions = LoomPeerAvatars.make(account: account, fallback: nil, placeholderFont: { _ in .avatar(12) })
    }

    func avatar(_ spec: ChatHeaderTitleAvatarSpec) -> String {
        let name = Self.prefix + "avatar:" + spec.key + ":" + ChatHeaderTitleParts.themeKey()
        if avatars[name] == nil {
            avatars = [name: spec]
        }
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || companions.handles(name)
    }

    func register(_ kind: String, _ image: LoomPixelImage) -> String {
        let name = Self.prefix + kind + ":" + String(UInt(bitPattern: ObjectIdentifier(image).hashValue), radix: 36)
        if images[name] == nil {
            images = images.filter { !$0.key.hasPrefix(Self.prefix + kind + ":") }
            images[name] = image
        }
        return name
    }

    func topic(_ file: TelegramMediaFile) -> String {
        let name = Self.prefix + "topic:" + file.resource.id.stringRepresentation + ":" + ChatHeaderTitleParts.themeKey()
        if topics[name] == nil {
            topics = [name: file]
        }
        return name
    }

    static func icon(_ kind: String, side: CGFloat) -> String {
        prefix + "icon:" + kind + ":" + String(Int(side)) + ":" + ChatHeaderTitleParts.themeKey()
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if !name.hasPrefix(Self.prefix) {
            return companions.loadImage(name, size: size, scale: scale, update: update)
        }
        if let image = images[name] {
            update(image, false)
            return nil
        }
        let rest = name.dropFirst(Self.prefix.count)
        if rest.hasPrefix("icon:") {
            let parts = rest.split(separator: ":")
            guard parts.count >= 3, let side = Int(parts[2]) else { return nil }
            let disposable = (Self.iconSignal(String(parts[1]), side: CGFloat(side)) |> deliverOnMainQueue).start(next: { image in
                update(image, false)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        if rest.hasPrefix("topic:"), let file = topics[name] {
            return Self.topicImage(file, side: 30, scale: scale, update: update)
        }
        if rest.hasPrefix("avatar:"), let spec = avatars[name] {
            let disposable = (Self.avatarSignal(spec, account: account, size: size, scale: scale) |> deliverOnMainQueue).start(next: { image, animated in
                update(image, animated)
            })
            return LoomImageRequest { disposable.dispose() }
        }
        return nil
    }

    static func avatarSignal(_ spec: ChatHeaderTitleAvatarSpec, account: Account, size: CGSize, scale: CGFloat) -> Signal<(LoomPixelImage?, Bool), NoError> {
        if spec.deleted {
            let icon = theme.icons[.deletedAccount], colors = theme.colors.peerColors(Int(spec.peer.id.id._internalGetInt64Value() % 7))
            return .single((emptyAvatarImage(size, type: .icon(colors: (colors.top.cgColor, colors.bottom.cgColor), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(size.height - 20, 50))), cornerRadius: nil), bubble: spec.peer.isMonoForum), false))
        }
        let photo: PeerPhoto = .peer(spec.peer, spec.representation, spec.nameColor, spec.letters, nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(12), synchronousLoad: false, disableForum: spec.disableForum)
    }

    static func iconSignal(_ kind: String, side: CGFloat) -> Signal<LoomPixelImage?, NoError> {
        let size = NSMakeSize(side, side)
        let icon: LoomPixelImage
        let inset: CGFloat
        switch kind {
        case "replies":
            icon = theme.icons[.chat_replies_avatar]
            inset = 14
        case "notes":
            icon = theme.icons[.chat_my_notes]
            inset = 4
        default:
            icon = theme.icons[.searchSaved]
            inset = 12
        }
        let colors = theme.colors.peerColors(5)
        return .single(emptyAvatarImage(size, type: .icon(colors: (colors.top.cgColor, colors.bottom.cgColor), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - inset, size.height - inset)), cornerRadius: nil), bubble: false))
    }

    static func topicImage(_ file: TelegramMediaFile, side: CGFloat, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if let resource = file.resource as? LocalBundleResource {
            guard let image = TelegramVectorIcons.named(resource.name) else { return nil }
            update(image.precomposed(resource.color?.cgColor, flipVertical: true, scale: scale), false)
            return nil
        }
        let size = NSMakeSize(side, side)
        guard let resource = file.resource as? ForumTopicIconResource, let make = TelegramUtilsHooks.shared.topicImage else { return nil }
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, emptyColor: nil)
        let disposable = (make(resource.title, resource.iconColor) |> map { data -> LoomPixelImage? in
            let context = data.execute(arguments, data.data)
            return context?.displayImage(content: true)
        } |> deliverOnMainQueue).start(next: { image in
            update(image, false)
        })
        return LoomImageRequest { disposable.dispose() }
    }
}

enum ChatHeaderStoryRingLoom {
    static let maxOuterInset: CGFloat = 3

    struct Ring: Equatable {
        var hasUnseen: Bool
        var closeFriends: Bool
        var live: Bool
        var total: Int
        var unseen: Int
    }

    static func activeColors(_ ring: Ring) -> [PlatformColor] {
        if theme.colors.parent.isMonochrome {
            let accent = theme.colors.accent
            let muted = theme.colors.darkGrayText
            if ring.live {
                return [accent, accent]
            }
            return ring.closeFriends ? [muted, accent] : [accent, muted]
        }
        if ring.live {
            return [PlatformColor(rgb: 0xFF3777), PlatformColor(rgb: 0xFF2D55)]
        }
        if ring.closeFriends {
            return [PlatformColor(rgb: 0x7CD636), PlatformColor(rgb: 0x26B470)]
        }
        return [PlatformColor(rgb: 0x34C76F), PlatformColor(rgb: 0x3DA1FD)]
    }

    static func inactiveColors() -> [PlatformColor] {
        if theme.colors.isDark {
            let color = theme.colors.grayText.withAlphaComponent(0.5)
            return [color, color]
        }
        return [PlatformColor(rgb: 0xD8D8E1), PlatformColor(rgb: 0xD8D8E1)]
    }

    static func loadingColors(_ ring: Ring) -> [PlatformColor] {
        if ring.hasUnseen {
            return ring.closeFriends ? [PlatformColor(rgb: 0x7CD636), PlatformColor(rgb: 0x26B470)] : [PlatformColor(rgb: 0x34C76F), PlatformColor(rgb: 0x3DA1FD)]
        }
        return inactiveColors()
    }

    private static func hexes(_ colors: [PlatformColor]) -> Value {
        .list(colors.map { .string($0.loomSRGBHex) })
    }

    static func value(_ ring: Ring, available: CGFloat, appear: Bool) -> Value {
        .record([
            "on": .bool(true),
            "appear": .bool(appear),
            "available": .double(Double(available)),
            "hasUnseen": .bool(ring.hasUnseen),
            "live": .bool(ring.live),
            "total": .int(ring.total),
            "unseen": .int(ring.unseen),
            "active": hexes(activeColors(ring)),
            "inactive": hexes(inactiveColors()),
            "loadingColors": hexes(loadingColors(ring)),
        ])
    }
}

struct ChatHeaderTitlePartsInput {
    var avatar: ChatHeaderTitleAvatarSource?
    var avatarHidden: Bool
    var avatarSize: CGFloat
    var hasCompanions: Bool
    var story: PeerExpiringStoryListContext.State?
    var live: LoomPixelImage?
    var topicFile: TelegramMediaFile?
}

extension ChatHeaderTitleLoomView {
    static func avatarSource(_ chatInteraction: ChatInteraction, peerView: PeerView?) -> ChatHeaderTitleAvatarSource? {
        let context = chatInteraction.interactionContext
        if let avatarPeer = chatInteraction.mode.customChatContents?.avatarPeer {
            return .peer(.plain(avatarPeer))
        }
        guard let peerView, let peer = peerViewMainPeer(peerView) else {
            return nil
        }
        if peer.id == repliesPeerId {
            return .icon("replies")
        } else if peer.id == context.peerId, chatInteraction.mode.isSavedMessagesThread {
            return .icon("notes")
        } else if peer.id == context.peerId {
            return .icon("saved")
        }
        if peer.isMonoForum, let main = peerViewMonoforumMainPeer(peerView) {
            return .peer(ChatHeaderTitleAvatarSpec(peer: peer, representation: main.smallProfileImage, nameColor: main.namePeerColor, letters: peerDisplayLetters(main), disableForum: !main.groupAccess.canManageDirect))
        }
        return .peer(.plain(peer))
    }

    static func topicFile(_ presentation: ChatPresentationInterfaceState) -> TelegramMediaFile? {
        guard let threadInfo = presentation.threadInfo, threadInfo.info.icon == nil, let make = TelegramUtilsHooks.shared.topicFile else { return nil }
        return make(threadInfo.info.title, threadInfo.info.iconColor, presentation.chatLocation.threadId == 1)
    }

    func installParts() {
        guard let view = document?.view else { return }
        view.inactivePauseRootId = documentKey.isEmpty ? "activities" : documentKey + "|activities"
        view.pausesWhenInactive = true
    }

    func fillParts(_ state: inout LoomRecord, _ input: ChatHeaderTitlePartsInput) {
        guard let parts = images as? ChatHeaderTitlePartsImages else { return }
        if let peer = statusPeer, ChatHeaderTitleStatusMark.isStatic(peer), let image = ChatHeaderTitleStatusMark.image(peer) {
            let size = image.backingSize
            state["mark"] = .record([
                "on": .bool(true),
                "image": .string(parts.register("status", image)),
                "w": .double(Double(size.width)),
                "h": .double(Double(size.height)),
            ])
        } else {
            state["mark"] = ChatHeaderTitleParts.emptyMark
        }
        state["topicIcon"] = .record([
            "on": .bool(input.topicFile != nil), "image": .string(input.topicFile.map(parts.topic) ?? ""),
            "emoji": .string(topicId.map(String.init) ?? ""), "fades": .int(topicFades),
        ])
        state["av"] = avatarValue(input, parts: parts)
    }

    private func avatarValue(_ input: ChatHeaderTitlePartsInput, parts: ChatHeaderTitlePartsImages) -> Value {
        guard let source = input.avatar else {
            drawsAvatar = false
            ringShown = nil
            return ChatHeaderTitleParts.emptyAvatar
        }
        drawsAvatar = true
        let size = input.avatarSize
        var fields: [String: Value] = ["live": .string(""), "liveOn": .bool(false), "size": .double(Double(size))]
        if let live = input.live {
            let liveSize = live.backingSize
            fields["liveOn"] = .bool(true)
            fields["live"] = .string(parts.register("live", live))
            fields["liveW"] = .double(Double(liveSize.width))
            fields["liveH"] = .double(Double(liveSize.height))
        }
        if input.avatarHidden {
            ringShown = nil
            fields["mode"] = .string("none")
            return .record(LoomRecord(fields))
        }
        let story = input.story.flatMap { $0.items.isEmpty ? nil : $0 }
        let inset: CGFloat = story != nil ? ChatHeaderStoryRingLoom.maxOuterInset : 0
        let side = size - inset * 2
        let image: String
        switch source {
        case let .peer(spec):
            image = parts.avatar(spec)
        case let .icon(kind):
            image = ChatHeaderTitlePartsImages.icon(kind, side: size)
        }
        fields["mode"] = .string("drawn")
        fields["image"] = .string(image)
        fields["side"] = .double(Double(side))
        fields["inset"] = .double(Double(inset))
        let appear = ringShown == false && story != nil
        let insetMoves = ringShown != nil && ringShown != (story != nil)
        fields["ia"] = .double(insetMoves ? 0.2 : 0)
        ringShown = story != nil
        if let story {
            let ring = ChatHeaderStoryRingLoom.Ring(hasUnseen: story.hasUnseen, closeFriends: story.hasUnseenCloseFriends, live: story.hasLiveItems, total: story.items.count, unseen: story.unseenCount)
            fields["ring"] = ChatHeaderStoryRingLoom.value(ring, available: side, appear: appear)
        } else {
            fields["ring"] = .record(["on": .bool(false)])
        }
        fields["holeOn"] = .bool(input.hasCompanions)
        return .record(LoomRecord(fields))
    }

    static func avatarElementId(documentKey: String) -> String {
        documentKey.isEmpty ? "avatar" : documentKey + "|avatar"
    }

    var avatarInteractionView: LoomHost? {
        document?.view.interactionView(id: ChatHeaderTitleLoomView.avatarElementId(documentKey: documentKey), capturesSnapshot: drawsAvatar)
    }

    var avatarImageInteractionView: LoomHost? {
        guard drawsAvatar else { return avatarInteractionView }
        return document?.view.interactionView(id: "avatar.image")
    }

    func pushStoryLoading(_ signal: Signal<Never, NoError>) -> Disposable {
        let show = DispatchWorkItem { [weak self] in
            self?.setStoryLoading(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: show)
        let finish: () -> Void = { [weak self] in
            show.cancel()
            self?.setStoryLoading(false)
        }
        let disposable = (signal |> deliverOnMainQueue).start(completed: finish)
        return ActionDisposable {
            disposable.dispose()
            Queue.mainQueue().async(finish)
        }
    }
}

public extension ChatHeaderBubblesView {
    var storyTransitionSlot: ObjectIdentifier? {
        titleLoom.avatarInteractionView.map(ObjectIdentifier.init)
    }

    func pushStoryLoading(signal: Signal<Never, NoError>) -> Disposable {
        titleLoom.drawsAvatar ? titleLoom.pushStoryLoading(signal) : signal.start()
    }
}
