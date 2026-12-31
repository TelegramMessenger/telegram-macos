import Foundation
import ColorPalette
import LoomApp
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import Colors

public extension WalletCard {
    func totalBalance(staked: Int64? = nil) -> Int64? {
        let total = balance.addingReportingOverflow(max(0, staked ?? stakedBalance ?? 0))
        return total.overflow ? nil : total.partialValue
    }
}

public extension EngineRawRenderedPeer {
    convenience init(_ foundPeer: FoundPeer) {
        let peer = foundPeer.peer._asPeer()
        self.init(peerId: peer.id, peers: EngineSimpleDictionary([peer.id: peer]), associatedMedia: [:])
    }

    convenience init(_ renderedPeer: EngineRenderedPeer) {
        self.init(peerId: renderedPeer.peerId, peers: EngineSimpleDictionary(renderedPeer.peers.mapValues { $0._asPeer() }), associatedMedia: renderedPeer.associatedMedia)
    }
}

public extension ChatContextResult {
    var maybeId: Int64 {
        Int64((id + type + (title ?? "") + (description ?? "")).hash)
    }
}

public extension AvailableReactions {
    var enabled: [AvailableReactions.Reaction] { reactions.filter(\.isEnabled) }
}

public extension SuggestedLocalizationInfo {
    func localizedKey(_ key: String) -> String {
        for entry in extractedEntries {
            if case let .string(entryKey, value) = entry, entryKey == key {
                return value
            }
        }
        return NSLocalizedString(key, comment: "")
    }
}

public extension TelegramGroup {
    var canPinMessage: Bool { !hasBannedPermission(.banPinMessages) }
}

public extension Signal {
    static func next(_ value: T) -> Signal<T, E> {
        Signal<T, E> { subscriber in
            subscriber.putNext(value)
            return EmptyDisposable
        }
    }
}

public extension CachedChannelData.LinkedDiscussionPeerId {
    var peerId: EnginePeer.Id? {
        if case let .known(peerId) = self { return peerId }
        return nil
    }
}

public extension CachedPeerAutoremoveTimeout {
    var timeout: CachedPeerAutoremoveTimeout.Value? {
        if case let .known(timeout) = self { return timeout }
        return nil
    }
}

public extension EngineStoryItem {
    var isLiveStream: Bool {
        if case .liveStream = media { return true }
        return false
    }
}

public extension EngineMessage.Index {
    func withUpdatedTimestamp(_ timestamp: Int32) -> EngineMessage.Index {
        EngineMessage.Index(id: id, timestamp: timestamp)
    }
    init(_ message: EngineRawMessage) {
        self.init(id: message.id, timestamp: message.timestamp)
    }
}

public func removeFile(at path: String) {
    try? FileManager.default.removeItem(atPath: path)
}

public extension EngineMessage.ForwardInfo {
    var authorTitle: String {
        author.flatMap { $0.displayTitle } ?? authorSignature ?? ""
    }
}

public extension TelegramMediaPoll {
    var title: String {
        if isClosed { return L.chat.pollTypeClosed }
        switch (kind, publicity) {
        case (.quiz, .anonymous): return L.chat.pollTypeAnonymousQuiz
        case (.quiz, .public): return L.chat.pollTypeQuiz
        case (.poll, .anonymous): return L.chat.pollTypeAnonymous
        case (.poll, .public): return L.chat.pollTypePublic
        }
    }

    var isMultiple: Bool {
        switch kind {
        case let .poll(multiple), let .quiz(multiple): return multiple
        }
    }

    var isQuiz: Bool {
        if case .quiz = kind { return true }
        return false
    }
}

public extension StarGift.Gift {
    var isAuction: Bool { availability != nil && flags.contains(.isAuction) }
}

public extension StarGift {
    var generic: StarGift.Gift? {
        if case let .generic(gift) = self { return gift }
        return nil
    }

    var unique: StarGift.UniqueGift? {
        if case let .unique(unique) = self { return unique }
        return nil
    }

    var backdropColor: [PlatformColor]? {
        guard let unique else { return nil }
        for attribute in unique.attributes {
            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                return [PlatformColor(UInt32(innerColor)), PlatformColor(UInt32(outerColor))].map(presentation.contentFilter.apply)
            }
        }
        return nil
    }
}

public extension TelegramMediaFile {
    var paintToText: Bool {
        for attr in attributes {
            if case let .CustomEmoji(_, paintToText, _, _) = attr { return paintToText }
        }
        return false
    }

    var emojiReference: StickerPackReference? {
        for attr in attributes {
            if case let .CustomEmoji(_, _, _, reference) = attr { return reference }
        }
        return nil
    }

    var packFileReference: FileMediaReference {
        (stickerReference ?? emojiReference).map { .stickerPack(stickerPack: $0, media: self) } ?? .standalone(media: self)
    }
}

public extension EngineRawMedia {
    var isWebm: Bool { (self as? TelegramMediaFile)?.mimeType == "video/webm" }
}

public func mediaDecodeIdentity(_ resource: EngineRawMediaResource, representation: EngineRawCachedMediaResourceRepresentation? = nil, data: Data?, complete: Bool = true) -> String? {
    guard complete, let data, !data.isEmpty else { return nil }
    switch resource {
    case is CloudFileMediaResource, is CloudDocumentMediaResource, is CloudPhotoSizeMediaResource, is CloudDocumentSizeMediaResource, is CloudPeerPhotoSizeMediaResource, is CloudStickerPackThumbnailMediaResource:
        break
    default:
        return nil
    }
    let base = representation.map { "\(resource.id.stringRepresentation)|\($0.uniqueId)" } ?? resource.id.stringRepresentation
    return "cloud:\(base):\(data.count)"
}

public extension EngineRawMediaResourceData {
    func content(of resource: EngineRawMediaResource, as representation: EngineRawCachedMediaResourceRepresentation? = nil) -> (Data?, String?) {
        let data = size == 0 ? nil : read()
        return (data, mediaDecodeIdentity(resource, representation: representation, data: data, complete: complete))
    }

    func fullSizeImage(of resource: EngineRawMediaResource, as representation: EngineRawCachedMediaResourceRepresentation? = nil) -> ImageRenderData {
        let (data, identity) = content(of: resource, as: representation)
        return ImageRenderData(nil, data, complete, fullSizeIdentity: identity)
    }
}

public func whileFetching<T, E, Source, Failure>(_ fetch: Signal<Source, Failure>?) -> (Signal<T, E>) -> Signal<T, E> {
    { values in
        Signal { subscriber in
            let fetching = fetch?.start()
            let reading = values.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
            return ActionDisposable {
                fetching?.dispose()
                reading.dispose()
            }
        }
    }
}

public func withThumbnail(_ thumbnail: Signal<(Data?, String?), NoError>) -> (Signal<ImageRenderData, NoError>) -> Signal<ImageRenderData, NoError> {
    { fullSize in
        thumbnail |> mapToSignal { data, identity in
            fullSize |> map { ImageRenderData(data, $0.fullSizeData, $0.fullSizeComplete, thumbnailIdentity: identity, fullSizeIdentity: $0.fullSizeIdentity) }
        }
    }
}

public func pictureData<Source, Failure>(_ fullSize: Signal<EngineRawMediaResourceData, NoError>, first: Signal<EngineRawMediaResourceData, NoError>? = nil, of resource: EngineRawMediaResource, as representation: EngineRawCachedMediaResourceRepresentation?, fetching fetch: Signal<Source, Failure>?, thumbnail: Signal<(Data?, String?), NoError>) -> Signal<ImageRenderData, NoError> {
    (first ?? fullSize) |> take(1) |> mapToSignal { data -> Signal<ImageRenderData, NoError> in
        if data.complete { return .single(data.fullSizeImage(of: resource, as: representation)) }
        return fullSize |> whileFetching(fetch) |> map { $0.fullSizeImage(of: resource, as: representation) } |> withThumbnail(thumbnail)
    }
}

public func uniquePeers(from peers: [EngineRawPeer]) -> [EngineRawPeer] {
    var seen = Set<EnginePeer.Id>()
    return peers.filter { seen.insert($0.id).inserted }
}

public func peerCompactDisplayTitles(_ peerIds: [EnginePeer.Id], _ dict: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>) -> String {
    return peerIds.compactMap { dict[$0]?.compactDisplayTitle }.joined(separator: ", ")
}

public extension EngineRawPeer {
    var maybePremiumRequired: Bool {
        (self as? TelegramUser).map { $0.flags.contains(.requirePremium) && !$0.flags.contains(.mutualContact) } ?? false
    }
}

public extension PeerColor {
    var nameColor: PeerNameColor? {
        if case let .preset(value) = self { return value }
        return nil
    }

    func nameColors(_ context: any AccountContextProtocol, isDark: Bool = theme.colors.isDark) -> PeerNameColors.Colors {
        nameColors(context.peerNameColors, isDark: isDark)
    }

    func nameColors(_ colors: PeerNameColors, isDark: Bool = theme.colors.isDark) -> PeerNameColors.Colors {
        switch self {
        case let .preset(value):
            return colors.get(value)
        case let .collectible(value):
            let light = value.colors.map { PlatformColor($0) }
            let palette = isDark ? (value.darkColors?.map { PlatformColor($0) } ?? light) : light
            return .init(colors: palette) ?? .init(main: PlatformColor(value.accentColor))
        }
    }

    func profileColors(_ context: any AccountContextProtocol) -> PeerNameColors.Colors {
        if case let .preset(value) = self { return context.peerNameColors.getProfile(value) }
        return nameColors(context)
    }

    func getUpdate(_ backgroundEmojiId: Int64?) -> UpdateNameColor {
        switch self {
        case let .preset(value): return .preset(color: value, backgroundEmojiId: backgroundEmojiId)
        case let .collectible(value): return .collectible(value)
        }
    }

    var collectibleId: Int64? {
        if case let .collectible(value) = self { return value.collectibleId }
        return nil
    }
}

public struct PeerEquatable: ValueEquatable {
    public let peer: EngineRawPeer
    public var id: EnginePeer.Id { peer.id }
    public init(peer: EngineRawPeer) { self.peer = peer }
    public init(_ peer: EngineRawPeer) { self.peer = peer }
    public init?(_ peer: EngineRawPeer?) {
        guard let peer else { return nil }
        self.peer = peer
    }
    public func isValueEqual(to rhs: PeerEquatable) -> Bool { peer.isEqual(rhs.peer) }
}

extension EngineRawMessage: @retroactive ValueEquatable {
    public func isValueEqual(to rhs: EngineRawMessage) -> Bool { isEqualMessages(self, rhs) }
}

extension LocalFileReferenceMediaResource: @retroactive ValueEquatable {
    public func isValueEqual(to rhs: LocalFileReferenceMediaResource) -> Bool { isEqual(to: rhs) }
}

extension RequestWebViewResult: @retroactive ValueEquatable {
    public func isValueEqual(to rhs: RequestWebViewResult) -> Bool {
        queryId == rhs.queryId && flags == rhs.flags && url == rhs.url
    }
}

extension TelegramPeerPhoto: @retroactive ValueEquatable {
    public func isValueEqual(to rhs: TelegramPeerPhoto) -> Bool {
        date == rhs.date && image.isEqual(to: rhs.image) && index == rhs.index && messageId == rhs.messageId && reference == rhs.reference && totalCount == rhs.totalCount
    }
}
