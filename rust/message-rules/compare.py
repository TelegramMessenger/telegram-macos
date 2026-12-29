#!/usr/bin/env python3
"""Runs BubbleMerge.swift and the permission rules of the app, with stand-in types for the engine, beside this crate on the same random inputs.

    python3 compare.py [out] --count 100000
"""
import argparse
import random
import re
import subprocess
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
PACKAGES = CRATE.parent.parent / "packages"
SOURCES = [
    PACKAGES / "ChatHistoryModel" / "Sources" / "ChatHistoryRules" / "BubbleMerge.swift",
    PACKAGES / "ChatModeTypes" / "Sources" / "ChatPermissions" / "MessageEditRules.swift",
    PACKAGES / "ChatModeTypes" / "Sources" / "ChatModeTypes" / "MessageUtils" / "MessagePermissions.swift",
    PACKAGES / "ChatModeTypes" / "Sources" / "MessageTypes" / "MessageExtras.swift",
]
CHAT_MODE_TYPES = PACKAGES / "ChatModeTypes" / "Sources"

# Stand-ins for the types of the engine: only what the rules read. `effectivelyIncoming`, `sourceAuthorInfo` and
# `authorSignatureAttribute` are the engine's own code. `hasPermission` and the sticker and video
# predicates of a file answer what the case says.
STAND_INS = r'''
public typealias EngineRawPeer = Peer
public typealias EngineRawMessage = Message
public typealias EngineRawMedia = Media
public typealias EngineCachedPeerData = CachedPeerData
public typealias EngineMessageHistoryThreadData = MessageHistoryThreadData
public enum EnginePeer { public typealias Id = PeerId }
public struct PeerId: Hashable {
    public struct Namespace: Hashable { let value: Int }
    public let namespace: Namespace
    public let id: Int
}
public enum Namespaces {
    public enum Peer { public static let CloudUser = PeerId.Namespace(value: 0), CloudChannel = PeerId.Namespace(value: 2), SecretChat = PeerId.Namespace(value: 3) }
    public enum Message {
        public static let Local: Int32 = 1
        public static let ScheduledCloud: Int32 = 3, ScheduledLocal: Int32 = 4, EphemeralLocal: Int32 = 7, WelcomeMessageCloud: Int32 = 9
        public static let allScheduled: Set<Int32> = [3, 4]
        public static let allEphemeral: Set<Int32> = [7, 8]
        public static let allWelcomeMessages: Set<Int32> = [9, 10]
    }
}
public enum RepliesPeerIds { public static var current = PeerId(namespace: .init(value: 0), id: 0) }
public let simpleDif: Int32 = 10 * 60
public class Peer {
    let id: PeerId
    var isCopyProtectionEnabled = false, isUser = false, isChannel = false, isGroup = false, isSupergroup = false, isBot = false, sends = false
    init(_ id: PeerId) { self.id = id }
    func canSendMessage(_ isThreadMode: Bool, threadData: MessageHistoryThreadData?) -> Bool { sends }
}
public final class TelegramUser: Peer {}
public struct CopyFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let copyProtectionEnabled = CopyFlags(rawValue: 1), myCopyProtectionEnabled = CopyFlags(rawValue: 2) }
public final class TelegramGroup: Peer { var flags: CopyFlags = [] }
public class CachedPeerData {}
public final class CachedUserData: CachedPeerData { var flags: CopyFlags = [] }
public final class TelegramChannel: Peer {
    public enum Info {
        public struct Broadcast { public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
            public static let messagesShouldHaveProfiles = Flags(rawValue: 1) }
            let flags: Flags }
        case broadcast(Broadcast), group(Int)
    }
    public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let isMonoforum = Flags(rawValue: 1)
        public static let copyProtectionEnabled = Flags(rawValue: 2) }
    let info: Info
    var flags: Flags
    var rights: [TelegramChannelPermission] = []
    func hasPermission(_ permission: TelegramChannelPermission) -> Bool { rights.contains(permission) }
    init(_ id: PeerId, _ info: Info, _ flags: Flags) { self.info = info; self.flags = flags; super.init(id) }
}
public enum TelegramChannelPermission { case sendText, editAllMessages, pinMessages, deleteAllMessages, sendSomething }
public final class TelegramSecretChat: Peer { var regularPeerId: PeerId { PeerId(namespace: .init(value: 0), id: 90) } }
public final class EphemeralMessageAttribute: MessageAttribute { let isForwardingDisabled: Bool; init(_ d: Bool) { isForwardingDisabled = d } }
public struct Timeout { let timeout: Int32 }
public let viewOnceTimeout: Int32 = 0x7fffffff
public struct MessageHistoryThreadData {}
public struct Network { let now: Int32; func getApproximateRemoteTimestamp() -> Int32 { now } }
public struct Account { let peerId: PeerId; let network: Network }
public struct LimitsConfiguration { let maxMessageEditingInterval: Int32 }
public protocol AccountContextProtocol { var peerId: PeerId { get }; var account: Account { get }; var limitConfiguration: LimitsConfiguration { get } }
public struct Context: AccountContextProtocol { public let peerId: PeerId; public let account: Account; public let limitConfiguration: LimitsConfiguration }
public enum ReplyThreadMode { case replies, comments, topic, savedMessages, saved }
public struct ReplyThread { let threadId: Int64; let head: MessageId? }
public enum ChatLocation {
    case peer(MessageId?), thread(ReplyThread)
    var threadMsgId: MessageId? { switch self { case let .peer(id): return id; case let .thread(data): return data.head } }
}
public enum ChatCustomContentsKind: Equatable {
    case welcomeMessages, searchHashtag(Int), aiAssistant, greetingMessageInput
    var isAIAssistant: Bool { self == .aiAssistant }
}
public final class ChatContents {
    let kind: ChatCustomContentsKind, canForwardMessages: Bool, allowsReplies: Bool
    init(_ k: ChatCustomContentsKind, _ f: Bool, _ r: Bool) { kind = k; canForwardMessages = f; allowsReplies = r }
}
public enum ChatMode {
    case history, scheduled, pinned, preview, thread(mode: ReplyThreadMode), customChatContents(contents: ChatContents), customLink(contents: Int)
    var customChatContents: ChatContents? { if case let .customChatContents(c) = self { return c }; return nil }
    var isSavedMode: Bool { if case .thread(.saved) = self { return true }; return false }
}
public protocol MessagePermissionSource: AnyObject { var permissionMode: ChatMode { get }; var permissionCachedData: CachedPeerData? { get } }
public final class Source: MessagePermissionSource {
    public let permissionMode: ChatMode; public let permissionCachedData: CachedPeerData?
    init(_ m: ChatMode, _ c: CachedPeerData?) { permissionMode = m; permissionCachedData = c }
}
public protocol MessageAttribute: AnyObject {}
public final class InlineBotMessageAttribute: MessageAttribute {}
public final class AutoremoveTimeoutMessageAttribute: MessageAttribute { let timeout: Int32; init(_ t: Int32) { timeout = t } }
public final class SuggestedPostMessageAttribute: MessageAttribute { let state: Int?; init(_ s: Int?) { state = s } }
public final class SourceReferenceMessageAttribute: MessageAttribute { let messageId: MessageId; init(_ p: PeerId) { messageId = MessageId(peerId: p, namespace: 0) } }
public final class SourceAuthorInfoMessageAttribute: MessageAttribute {
    let originalAuthor: PeerId?, originalAuthorName: String?, originalOutgoing: Bool
    init(_ a: PeerId?, _ n: String?, _ o: Bool) { originalAuthor = a; originalAuthorName = n; originalOutgoing = o }
}
public final class AuthorSignatureMessageAttribute: MessageAttribute { let signature: String; init(_ s: String) { signature = s } }
public final class PaidStarsMessageAttribute: MessageAttribute {}
public final class ReplyMarkupMessageAttribute: MessageAttribute {
    public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let inline = Flags(rawValue: 1) }
    let flags: Flags, rows: [Int]
    init(_ inline: Bool, _ hasRows: Bool) { flags = inline ? .inline : []; rows = hasRows ? [1] : [] }
}
public final class OtherAttribute: MessageAttribute {}
public protocol Media: AnyObject {}
public final class TelegramMediaStory: Media { let isMention: Bool; init(_ m: Bool) { isMention = m } }
public struct VideoFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let instantRoundVideo = VideoFlags(rawValue: 1) }
public enum TelegramMediaFileAttribute { case Sticker, Video(Int, Int, VideoFlags, Int, Int, Int, Int), Other }
public final class TelegramMediaFile: Media {
    let attributes: [TelegramMediaFileAttribute]
    var isStaticSticker = false, isAnimatedSticker = false, isInstantVideo = false, isEmojiAnimatedSticker = false
    init(_ a: [TelegramMediaFileAttribute]) { attributes = a }
}
public final class TelegramMediaContact: Media {}
public final class TelegramMediaMap: Media {}
public final class TelegramMediaDice: Media {}
public final class TelegramMediaPoll: Media {}
public final class TelegramMediaTodo: Media {}
public enum TelegramMediaActionType { case historyScreenshot, other }
public final class TelegramMediaAction: Media { var action = TelegramMediaActionType.other }
public final class TelegramMediaExpiredContent: Media {}
public protocol EngineCustomMedia: Media {}
public final class OtherMedia: EngineCustomMedia {}
public enum EngineMedia {
    case file(TelegramMediaFile), contact(TelegramMediaContact), action(TelegramMediaAction), geo(TelegramMediaMap)
    case dice(TelegramMediaDice), poll(TelegramMediaPoll), story(TelegramMediaStory), todo(TelegramMediaTodo)
    case expiredContent(TelegramMediaExpiredContent), custom(EngineCustomMedia)

    init(_ media: Media) {
        switch media {
        case let file as TelegramMediaFile: self = .file(file)
        case let contact as TelegramMediaContact: self = .contact(contact)
        case let action as TelegramMediaAction: self = .action(action)
        case let geo as TelegramMediaMap: self = .geo(geo)
        case let dice as TelegramMediaDice: self = .dice(dice)
        case let poll as TelegramMediaPoll: self = .poll(poll)
        case let story as TelegramMediaStory: self = .story(story)
        case let todo as TelegramMediaTodo: self = .todo(todo)
        case let expired as TelegramMediaExpiredContent: self = .expiredContent(expired)
        case let custom as EngineCustomMedia: self = .custom(custom)
        default: preconditionFailure("Unknown media type")
        }
    }
}
public struct MessageId: Equatable { let peerId: PeerId; let namespace: Int32; var id: Int32 = 0 }
public struct MessageFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let Incoming = MessageFlags(rawValue: 1)
    public static let Unsent = MessageFlags(rawValue: 2)
    public static let Failed = MessageFlags(rawValue: 4)
    public static let Sending = MessageFlags(rawValue: 8), CopyProtected = MessageFlags(rawValue: 16) }
public struct ForwardFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let isImported = ForwardFlags(rawValue: 1) }
public struct MessageForwardInfo { let author: Peer?; let authorSignature: String?; let date: Int32; let flags: ForwardFlags }
public final class EngineMessage {
    public typealias Flags = MessageFlags
    private let impl: Message
    init(_ impl: Message) { self.impl = impl }
    var id: MessageId { impl.id }
    var timestamp: Int32 { impl.timestamp }
    var flags: Flags { impl.flags }
    var forwardInfo: MessageForwardInfo? { impl.forwardInfo }
    var attributes: [MessageAttribute] { impl.attributes }
    var media: [Media] { impl.media }
    var peers: [PeerId: Peer] { impl.peers }
    func effectivelyIncoming(_ account: PeerId) -> Bool { impl.effectivelyIncoming(account) }
}
public final class Message {
    let id: MessageId, timestamp: Int32, flags: MessageFlags, forwardInfo: MessageForwardInfo?, author: Peer?
    let attributes: [MessageAttribute], media: [Media], peers: [PeerId: Peer]
    var activeEphemeralReplacementMessage: Message? { nil }
    var adAttribute: Int?, isExpiredStory = false, consumableContent: Int?, autoclearTimeout: Timeout?, autoremoveAttribute: Timeout?
    var extendedMedia: Media?, anyMedia: Media?, chatPeerIsBot = false
    func chatPeer(_ account: PeerId) -> Peer? { let peer = Peer(account); peer.isBot = chatPeerIsBot; return peer }
    var isScheduledMessage: Bool {
        return self.id.namespace == Namespaces.Message.ScheduledCloud || self.id.namespace == Namespaces.Message.ScheduledLocal
    }
    func isCopyProtected() -> Bool {
        if self.flags.contains(.CopyProtected) {
            return true
        } else if let group = self.peers[self.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
            return true
        } else if let channel = self.peers[self.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
            return true
        } else {
            return false
        }
    }
    init(id: MessageId, timestamp: Int32, flags: MessageFlags, forwardInfo: MessageForwardInfo?, author: Peer?,
         attributes: [MessageAttribute], media: [Media], peers: [PeerId: Peer]) {
        self.id = id; self.timestamp = timestamp; self.flags = flags; self.forwardInfo = forwardInfo; self.author = author
        self.attributes = attributes; self.media = media; self.peers = peers
    }
    var sourceAuthorInfo: SourceAuthorInfoMessageAttribute? {
        for attribute in self.attributes { if let attribute = attribute as? SourceAuthorInfoMessageAttribute { return attribute } }
        return nil
    }
    var authorSignatureAttribute: AuthorSignatureMessageAttribute? {
        for attribute in self.attributes { if let attribute = attribute as? AuthorSignatureMessageAttribute { return attribute } }
        return nil
    }
    func effectivelyIncoming(_ accountPeerId: PeerId) -> Bool {
        if self.id.peerId == accountPeerId {
            if let sourceAuthorInfo = self.sourceAuthorInfo {
                if sourceAuthorInfo.originalOutgoing {
                    return false
                } else if let originalAuthor = sourceAuthorInfo.originalAuthor, originalAuthor == accountPeerId {
                    return false
                }
            } else if let forwardInfo = self.forwardInfo {
                if let author = forwardInfo.author, author.id == accountPeerId {
                    return false
                }
            }
            if self.forwardInfo != nil {
                return true
            } else {
                return false
            }
        } else if self.author?.id == accountPeerId {
            if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                return true
            }
            return false
        } else if self.flags.contains(.Incoming) {
            return true
        } else if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            return true
        } else {
            return false
        }
    }
}
let texts = ["", "Anna", "\u{e9}", "e\u{301}", "\u{2126}", "\u{3a9}", "e"]
struct Numbers {
    var words: [Substring], index = 0
    mutating func next() -> Int { index += 1; return Int(words[index - 1])! }
    mutating func flag() -> Bool { next() != 0 }
    mutating func peer() -> PeerId? { let c = next(); return c < 0 ? nil : PeerId(namespace: .init(value: c / 100), id: c % 100) }
    mutating func text() -> String? { let i = next(); return i < 0 ? nil : texts[i] }
}
'''

DRIVER = r'''
func read(_ n: inout Numbers) -> Message {
    let peerId = n.peer()!, namespace = Int32(n.next()), timestamp = Int32(n.next()), incoming = n.flag()
    var forward: MessageForwardInfo?
    if n.flag() {
        let author = n.peer().map(Peer.init), signature = n.text(), date = Int32(n.next())
        forward = MessageForwardInfo(author: author, authorSignature: signature, date: date, flags: n.flag() ? .isImported : [])
    }
    let author = n.peer().map(Peer.init)
    var attributes: [MessageAttribute] = []
    for _ in 0 ..< n.next() {
        switch n.next() {
        case 0: attributes.append(SourceReferenceMessageAttribute(n.peer()!))
        case 1: let a = n.peer(), name = n.text(); attributes.append(SourceAuthorInfoMessageAttribute(a, name, n.flag()))
        case 2: attributes.append(AuthorSignatureMessageAttribute(n.text()!))
        case 3: attributes.append(PaidStarsMessageAttribute())
        case 4: let inline = n.flag(); attributes.append(ReplyMarkupMessageAttribute(inline, n.flag()))
        default: attributes.append(OtherAttribute())
        }
    }
    var media: [Media] = []
    for _ in 0 ..< n.next() {
        switch n.next() {
        case 0: media.append(TelegramMediaStory(n.flag()))
        case 1:
            var file: [TelegramMediaFileAttribute] = []
            for _ in 0 ..< n.next() {
                switch n.next() {
                case 0: file.append(.Sticker)
                case 1: file.append(.Video(0, 0, n.flag() ? .instantRoundVideo : [], 0, 0, 0, 0))
                default: file.append(.Other)
                }
            }
            media.append(TelegramMediaFile(file))
        case 2: media.append(TelegramMediaAction())
        case 3: media.append(TelegramMediaExpiredContent())
        default: media.append(OtherMedia())
        }
    }
    var peers: [PeerId: Peer] = [:]
    for _ in 0 ..< n.next() {
        let id = n.peer()!
        let peer: Peer
        switch n.next() {
        case 0: peer = Peer(id)
        case 1: peer = TelegramChannel(id, .group(0), n.flag() ? .isMonoforum : [])
        case 2: peer = TelegramChannel(id, .broadcast(.init(flags: [])), n.flag() ? .isMonoforum : [])
        default: peer = TelegramChannel(id, .broadcast(.init(flags: .messagesShouldHaveProfiles)), n.flag() ? .isMonoforum : [])
        }
        if peers[id] == nil { peers[id] = peer }
    }
    return Message(id: MessageId(peerId: peerId, namespace: namespace), timestamp: timestamp, flags: incoming ? .Incoming : [],
                   forwardInfo: forward, author: author, attributes: attributes, media: media, peers: peers)
}
func editMedia(_ n: inout Numbers) -> Media? {
    switch n.next() {
    case 0:
        let file = TelegramMediaFile([])
        file.isStaticSticker = n.flag(); file.isAnimatedSticker = n.flag(); file.isInstantVideo = n.flag()
        return file
    case 1: return TelegramMediaContact()
    case 2: return TelegramMediaAction()
    case 3: return TelegramMediaMap()
    case 4: return TelegramMediaDice()
    case 5: return TelegramMediaPoll()
    case 6: return TelegramMediaStory(false)
    case 7: return TelegramMediaTodo()
    case 8: return OtherMedia()
    default: return nil
    }
}
func edit(_ n: inout Numbers, _ base: Message, _ account: PeerId) -> [Bool] {
    var flags = base.flags
    if n.flag() { flags.insert(.Unsent) }
    if n.flag() { flags.insert(.Failed) }
    let first = editMedia(&n)
    let secret = n.flag()
    var rights: [TelegramChannelPermission] = []
    for permission in [TelegramChannelPermission.sendText, .editAllMessages, .pinMessages] where n.flag() { rights.append(permission) }
    var attributes = base.attributes
    for _ in 0 ..< n.next() {
        switch n.next() {
        case 0: attributes.append(InlineBotMessageAttribute())
        case 1: attributes.append(AutoremoveTimeoutMessageAttribute(Int32(n.next())))
        case 2: attributes.append(SuggestedPostMessageAttribute(n.flag() ? 1 : nil))
        default: attributes.append(OtherAttribute())
        }
    }
    var peers = base.peers
    (peers[base.id.peerId] as? TelegramChannel)?.rights = rights
    if secret { peers[base.id.peerId] = TelegramSecretChat(base.id.peerId) }
    let message = Message(id: base.id, timestamp: base.timestamp, flags: flags, forwardInfo: base.forwardInfo, author: base.author,
                          attributes: attributes, media: first.map { [$0] } ?? [], peers: peers)
    let media = editMedia(&n).map(EngineMedia.init)
    let emoji = n.flag(), timestamp = Int32(n.next()), interval = Int32(n.next())
    let channel = message.peers[message.id.peerId] as? TelegramChannel
    let ignorePoll = n.flag()
    return [canEditMessage(EngineMessage(message), media: media, isAnimatedEmoji: emoji, accountPeerId: account, timestamp: timestamp, interval: interval, ignorePoll: ignorePoll),
            hasFixedContent(media, isAnimatedEmoji: emoji, ignorePoll: true),
            channel.map { canManageOwnChannelPost(message.flags, isService: message.media.first is TelegramMediaAction, channel: $0) } ?? false]
        + permissions(&n, message, secret, account, timestamp, interval, ignorePoll)
}
func permissions(_ n: inout Numbers, _ base: Message, _ secret: Bool, _ account: PeerId, _ timestamp: Int32, _ interval: Int32, _ ignorePoll: Bool) -> [Bool] {
    let deleteAll = n.flag(), sendSomething = n.flag(), messageId = Int32(n.next()), sending = n.flag(), protected = n.flag()
    let kind = n.next(), isUser = n.flag(), flag = n.flag(), enabled = n.flag(), cached = n.flag()
    let regular = n.flag(), canSend = n.flag(), channelOrGroup = n.flag()
    let peerId = base.id.peerId
    var peers = base.peers
    if secret { peers[peerId] = TelegramSecretChat(peerId) }
    if let channel = peers[peerId] as? TelegramChannel {
        if deleteAll { channel.rights.append(.deleteAllMessages) }
        if sendSomething { channel.rights.append(.sendSomething) }
        if flag { channel.flags.insert(.copyProtectionEnabled) }
    } else if !secret {
        switch kind {
        case 0: peers[peerId] = nil
        case 1: let user = TelegramUser(peerId); user.isUser = isUser; peers[peerId] = user
        case 2: let group = TelegramGroup(peerId); group.flags = flag ? .copyProtectionEnabled : []; peers[peerId] = group
        default: peers[peerId] = Peer(peerId)
        }
    }
    if let peer = peers[peerId] {
        peer.isCopyProtectionEnabled = enabled
        var main: Peer? = peer
        if let chat = peer as? TelegramSecretChat {
            main = regular ? Peer(chat.regularPeerId) : nil
            peers[chat.regularPeerId] = main
        }
        main?.sends = canSend
        main?.isGroup = channelOrGroup
    }
    let bot = n.flag(), disabled = n.flag(), expired = n.flag(), consumable = n.flag()
    let autoclear = n.next(), autoremove = n.next()
    let ad = n.flag(), extendedAction = n.flag(), screenshot = n.flag()
    var flags = base.flags
    if sending { flags.insert(.Sending) }
    if protected { flags.insert(.CopyProtected) }
    var attributes = base.attributes
    if disabled { attributes.append(EphemeralMessageAttribute(true)) }
    var media = base.media
    if screenshot { let note = TelegramMediaAction(); note.action = .historyScreenshot; media.append(note) }
    let anyMedia = editMedia(&n)
    let emoji = n.flag()
    (anyMedia as? TelegramMediaFile)?.isEmojiAnimatedSticker = emoji
    let modeKind = n.next(), contentsKind = n.next(), canForward = n.flag(), allowsReplies = n.flag()
    let thread = [ReplyThreadMode.replies, .comments, .topic, .savedMessages, .saved][n.next()]
    let kinds: [ChatCustomContentsKind] = [.welcomeMessages, .searchHashtag(0), .aiAssistant, .greetingMessageInput]
    let mode: ChatMode
    switch modeKind {
    case 0: mode = .history
    case 1: mode = .scheduled
    case 2: mode = .pinned
    case 3: mode = .preview
    case 4: mode = .thread(mode: thread)
    case 5: mode = .customChatContents(contents: ChatContents(kinds[contentsKind], canForward, allowsReplies))
    default: mode = .customLink(contents: 0)
    }
    let isHead = n.flag(), chatPeerId = n.peer()!, threadId = n.next()
    let message = Message(id: MessageId(peerId: peerId, namespace: base.id.namespace, id: messageId), timestamp: base.timestamp, flags: flags,
                          forwardInfo: base.forwardInfo, author: base.author, attributes: attributes, media: media, peers: peers)
    message.adAttribute = ad ? 1 : nil
    message.isExpiredStory = expired
    message.consumableContent = consumable ? 1 : nil
    message.autoclearTimeout = autoclear == -2 ? nil : Timeout(timeout: Int32(autoclear))
    message.autoremoveAttribute = autoremove == -2 ? nil : Timeout(timeout: Int32(autoremove))
    message.extendedMedia = extendedAction ? TelegramMediaAction() : nil
    message.anyMedia = anyMedia
    message.chatPeerIsBot = bot
    let cachedData = CachedUserData()
    cachedData.flags = cached ? .myCopyProtectionEnabled : []
    let source = Source(mode, cachedData)
    let context = Context(peerId: account, account: Account(peerId: account, network: Network(now: timestamp)), limitConfiguration: LimitsConfiguration(maxMessageEditingInterval: interval))
    let head: MessageId? = isHead ? message.id : nil
    let location = threadId < 0 ? ChatLocation.peer(head) : ChatLocation.thread(ReplyThread(threadId: Int64(threadId), head: head))
    return [canDeleteMessage(message, account: context.account, chatLocation: location, mode: mode),
            canForwardMessage(message, chatInteraction: source),
            canReplyMessage(message, peerId: chatPeerId, chatLocation: location, mode: mode),
            canEditMessage(message, chatInteraction: source, context: context, ignorePoll: ignorePoll),
            canFactCheck(message),
            canReportMessage(message, context),
            message.isCopyProtected(cachedData: cachedData)]
}
while let line = readLine() {
    var n = Numbers(words: line.split(separator: " "))
    let account = n.peer()!
    RepliesPeerIds.current = n.peer()!
    let window = Int32(n.next())
    let rule = BubbleRunRule(window: window, joinsRoundVideos: n.flag())
    let upper = read(&n), lower = read(&n)
    let answers = [shouldMergeBubbles(upper: upper, lower: lower, accountPeerId: account, rule: rule),
                   isSameListAuthor(upper: upper, lower: lower, accountPeerId: account),
                   isSameListAuthor(upper: upper, lower: lower, accountPeerId: nil)] + edit(&n, upper, account)
    print(answers.map { $0 ? "1" : "0" }.joined())
}
'''

# Namespace * 100 + id: two users, a group, two channels, a secret chat.
PEERS = (1, 2, 107, 205, 206, 308)
TIMES = (0, 1, 599, 600, 601, -600, 2**31 - 1, -(2**31))


def one(rng, choices, often):
    """Mostly `often`, so that two messages are alike enough to reach the late rules."""
    return often if rng.random() < 0.85 else rng.choice(choices)


def message(rng, base):
    peer = one(rng, PEERS, base["peer"])
    words = [peer, one(rng, (0, 1, 7, 8, 9, 10), base["namespace"]), one(rng, TIMES, 0), one(rng, (0, 1), base["incoming"])]
    if one(rng, (0, 1), base["forward"]):
        words += [1, one(rng, (-1,) + PEERS, base["original"]), one(rng, range(-1, 7), -1), one(rng, TIMES, 0),
                  one(rng, (0, 1), base["imported"])]
    else:
        words.append(0)
    words.append(one(rng, (-1,) + PEERS, base["author"]))
    attributes = []
    for _ in range(rng.choice((0, 0, 1, 1, 2, 3))):
        kind = rng.randrange(6)
        attributes.append([kind] + {
            0: lambda: [rng.choice(PEERS)],
            1: lambda: [rng.choice((-1,) + PEERS), rng.randrange(-1, 7), one(rng, (1,), 0)],
            2: lambda: [rng.randrange(7)],
            4: lambda: [rng.randrange(2), rng.randrange(2)],
        }.get(kind, list)())
    words += [len(attributes)] + [word for attribute in attributes for word in attribute]
    media = []
    for _ in range(rng.choice((0, 0, 0, 1, 1, 2))):
        kind = rng.randrange(5)
        extra = []
        if kind == 0:
            extra = [rng.randrange(2)]
        elif kind == 1:
            files = [rng.randrange(3) for _ in range(rng.randrange(4))]
            extra = [len(files)]
            for file in files:
                extra += [file] + ([rng.randrange(2)] if file == 1 else [])
        media.append([kind] + extra)
    words += [len(media)] + [word for item in media for word in item]
    peers = [p for p in PEERS if rng.random() < 0.7]
    words.append(len(peers))
    for p in peers:
        kind = base["kind"] if p == base["peer"] and rng.random() < 0.9 else rng.randrange(4)
        words += [p, kind] + ([one(rng, (0, 1), 0)] if kind else [])
    return words


def edit_media(rng):
    kind = rng.randrange(-1, 9) if rng.random() < 0.4 else rng.choice((-1, -1, 8))
    return [kind] + ([rng.randrange(2) for _ in range(3)] if kind == 0 else [])


def edit(rng):
    rare = lambda: int(rng.random() < 0.08)
    attributes = []
    if rng.random() < 0.3:
        for _ in range(rng.randrange(1, 4)):
            kind = rng.choice((0, 1, 2, 2, 3))
            attributes.append([kind] + ([rng.choice((0, 59, 60, 61, -1))] if kind == 1 else [rng.randrange(2)] if kind == 2 else []))
    words = [rare(), rare()] + edit_media(rng) + [rare()] + [rng.randrange(2) for _ in range(3)]
    words += [len(attributes)] + [word for attribute in attributes for word in attribute]
    words += edit_media(rng) + [rng.randrange(2), rng.choice(TIMES), rng.choice(TIMES + (172800, 2**31 - 1)), rng.randrange(2)]
    return words


def permissions(rng):
    rare = lambda: int(rng.random() < 0.08)
    bit = lambda: rng.randrange(2)
    timeout = lambda: -2 if rng.random() < 0.7 else rng.choice((0, 60, 61, 2**31 - 1))
    words = [bit(), bit(), rng.choice((7, 8)), rare(), rare()]
    words += [rng.randrange(4), bit(), rare(), rare(), rare(), bit(), bit(), bit(), bit()]
    words += [rare(), rare(), int(rng.random() < 0.3), timeout(), timeout(), rare(), rare(), rare()]
    words += edit_media(rng) + [rare()]
    words += [rng.choice((0, 0, 0, 1, 2, 3, 4, 4, 5, 5, 6)), rng.randrange(4), bit(), bit(), rng.randrange(5)]
    words += [rare(), rng.choice(PEERS), rng.choice((-1, -1, 7, 8, 9))]
    return words


def case(rng):
    peer = rng.choice(PEERS)
    base = {"peer": peer, "namespace": rng.choice((0, 0, 0, 7, 9)), "incoming": rng.randrange(2),
            "forward": rng.random() < 0.3, "imported": rng.randrange(2), "original": rng.choice((-1,) + PEERS),
            "author": rng.choice((-1, peer, peer, 1, 2)), "kind": rng.randrange(4)}
    words = [rng.choice((1, 2, peer)), rng.choice((1, peer, 99)), one(rng, (0, 1, 2**31 - 1, -1), 600), rng.randrange(2)]
    return " ".join(map(str, words + message(rng, base) + message(rng, base) + edit(rng) + permissions(rng)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", nargs="?")
    parser.add_argument("--count", type=int, default=100000)
    args = parser.parse_args()
    out = Path(args.out or tempfile.mkdtemp())
    out.mkdir(parents=True, exist_ok=True)
    app = "import Foundation\n" + "".join(re.sub(r"(?m)^import .*\n", "", source.read_text()) for source in SOURCES)
    permissions_of = CHAT_MODE_TYPES / "ChatPermissions"
    deletion = (permissions_of / "MessageDeletion.swift").read_text()
    app += deletion[deletion.index("public func canDelete(") :]
    protection = (permissions_of / "CopyProtection.swift").read_text()
    app += protection[protection.index("public extension EngineRawPeer") : protection.index("public extension TelegramEngine")]
    theme = (PACKAGES / "TelegramTheme" / "Sources" / "TelegramTheme" / "ChatTypeExtensions.swift").read_text()
    main_peer = theme[theme.index("public func coreMessageMainPeer(") :]
    app += main_peer[: main_peer.index("\n}\n") + 3]
    (out / "main.swift").write_text(STAND_INS + app + DRIVER)
    subprocess.run(["swiftc", "-O", "-package-name", "compare", str(out / "main.swift"), "-o", str(out / "swift-side")], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "--target-dir", str(out / "target")], cwd=CRATE, check=True)
    rng = random.Random(1)
    lines = [case(rng) for _ in range(args.count)]
    text = ("\n".join(lines) + "\n").encode()
    swift, rust = (
        subprocess.run([str(program)], input=text, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")[:-1]
        for program in (out / "swift-side", out / "target" / "release" / "examples" / "compare")
    )
    different = [i for i, (a, b) in enumerate(zip(swift, rust)) if a != b]
    missing = abs(len(lines) - len(swift)) + abs(len(lines) - len(rust))
    yes = [sum(answer[k] == "1" for answer in swift) for k in range(13)]
    print(f"{len(lines)} cases, {len(different)} differences, {missing} missing; yes answers {yes}")
    for i in different[:3]:
        print(lines[i], "\n swift", swift[i], "rust", rust[i])
    raise SystemExit(1 if different or missing else 0)


if __name__ == "__main__":
    main()
