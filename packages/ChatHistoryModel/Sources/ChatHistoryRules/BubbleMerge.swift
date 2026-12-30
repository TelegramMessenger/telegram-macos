import RepliesPeerIds
import TelegramCore

public struct BubbleRunRule: Equatable {
    public let window: Int32
    public let joinsRoundVideos: Bool

    public init(window: Int32, joinsRoundVideos: Bool) {
        self.window = window
        self.joinsRoundVideos = joinsRoundVideos
    }

    public static let standard = BubbleRunRule(window: simpleDif, joinsRoundVideos: false)
}

private func mediaBreaksBubbleMerge(_ media: EngineRawMedia, rule: BubbleRunRule) -> Bool {
    if let story = media as? TelegramMediaStory { return story.isMention }
    if let file = media as? TelegramMediaFile {
        for attribute in file.attributes {
            switch attribute {
            case .Sticker: return false
            case let .Video(_, _, flags, _, _, _, _) where flags.contains(.instantRoundVideo): return !rule.joinsRoundVideos
            default: break
            }
        }
        return false
    }
    return media is TelegramMediaAction || media is TelegramMediaExpiredContent
}

private struct BubbleMergeAttributes {
    var sourceRefPeerId: EnginePeer.Id?
    var sourceAuthor: SourceAuthorInfoMessageAttribute?
    var authorSignature: String?
    var hasPaidStars = false
    var hasInlineMarkup = false

    init(_ message: EngineRawMessage, needSourceRef: Bool, needInlineMarkup: Bool) {
        guard !message.attributes.isEmpty else { return }
        var sawMarkup = false
        for attribute in message.attributes {
            if needSourceRef, sourceRefPeerId == nil, let attr = attribute as? SourceReferenceMessageAttribute {
                sourceRefPeerId = attr.messageId.peerId
            } else if sourceAuthor == nil, let attr = attribute as? SourceAuthorInfoMessageAttribute {
                sourceAuthor = attr
            } else if authorSignature == nil, let attr = attribute as? AuthorSignatureMessageAttribute {
                authorSignature = attr.signature
            } else if !hasPaidStars, attribute is PaidStarsMessageAttribute {
                hasPaidStars = true
            } else if needInlineMarkup, !sawMarkup, let attr = attribute as? ReplyMarkupMessageAttribute {
                sawMarkup = true
                hasInlineMarkup = attr.flags.contains(.inline) && !attr.rows.isEmpty
            }
        }
    }
}

private func resolvedAuthorId(_ message: EngineRawMessage, useRawAuthor: Bool, sourceRefPeerId: EnginePeer.Id?, sourceAuthor: SourceAuthorInfoMessageAttribute?) -> EnginePeer.Id? {
    if useRawAuthor { return message.author?.id }
    var authorId = message.author?.id
    if let sourceRefPeerId {
        authorId = message.id.peerId == RepliesPeerIds.current
            ? (message.forwardInfo?.author?.id ?? authorId)
            : message.peers[sourceRefPeerId]?.id
    }
    return sourceAuthor?.originalAuthor.map { message.peers[$0]?.id } ?? authorId
}

private func bubbleEffectivelyIncoming(_ message: EngineRawMessage, accountPeerId: EnginePeer.Id, channel: TelegramChannel?, sourceAuthor: SourceAuthorInfoMessageAttribute?) -> Bool {
    if message.id.peerId == accountPeerId {
        if let sourceAuthor {
            if sourceAuthor.originalOutgoing || sourceAuthor.originalAuthor == accountPeerId { return false }
        } else if message.forwardInfo?.author?.id == accountPeerId {
            return false
        }
        return message.forwardInfo != nil
    }
    let isBroadcast: Bool = {
        if let channel, case .broadcast = channel.info { return true }
        return false
    }()
    if message.author?.id == accountPeerId { return isBroadcast }
    return message.flags.contains(.Incoming) || isBroadcast
}

private func resolvedAnonymousAdminSignature(_ channel: TelegramChannel?, authorId: EnginePeer.Id?, authorSignature: String?) -> String? {
    guard let channel, case .group = channel.info, authorId == channel.id, let signature = authorSignature, !signature.isEmpty else { return nil }
    return signature
}

private func sameImportedSender(_ upper: EngineRawMessage, _ lower: EngineRawMessage) -> Bool? {
    let (upper, lower) = (upper.forwardInfo, lower.forwardInfo)
    let imported = [upper, lower].filter { $0?.flags.contains(.isImported) == true }.count
    guard imported == 2 else { return imported == 0 ? nil : false }
    return upper?.author?.id == lower?.author?.id && (upper?.author != nil || upper?.authorSignature == lower?.authorSignature)
}

public func isSameListAuthor(upper: EngineRawMessage, lower: EngineRawMessage, accountPeerId: EnginePeer.Id?) -> Bool {
    let authorId = upper.author?.id
    guard sameImportedSender(upper, lower) ?? (authorId == lower.author?.id) else { return false }
    let upperIncoming = accountPeerId.map(upper.effectivelyIncoming) ?? upper.flags.contains(.Incoming)
    let lowerIncoming = accountPeerId.map(lower.effectivelyIncoming) ?? lower.flags.contains(.Incoming)
    guard upperIncoming == lowerIncoming else { return false }
    func signature(_ msg: EngineRawMessage) -> String? {
        guard msg.id.peerId.namespace == Namespaces.Peer.CloudChannel else { return nil }
        return resolvedAnonymousAdminSignature(msg.peers[msg.id.peerId] as? TelegramChannel, authorId: authorId, authorSignature: msg.authorSignatureAttribute?.signature)
    }
    return signature(upper) == signature(lower)
}

public func shouldMergeBubbles(upper: EngineRawMessage, lower: EngineRawMessage, accountPeerId: EnginePeer.Id, rule: BubbleRunRule = .standard) -> Bool {
    let peerId = upper.id.peerId
    guard peerId == lower.id.peerId else { return false }

    let upperWelcome = Namespaces.Message.allWelcomeMessages.contains(upper.id.namespace)
    let lowerWelcome = Namespaces.Message.allWelcomeMessages.contains(lower.id.namespace)
    guard (upperWelcome || Namespaces.Message.allEphemeral.contains(upper.id.namespace)) == (lowerWelcome || Namespaces.Message.allEphemeral.contains(lower.id.namespace)) else {
        return false
    }

    let upperForward = upper.forwardInfo
    let lowerForward = lower.forwardInfo
    let bothImported = upperForward?.flags.contains(.isImported) == true && lowerForward?.flags.contains(.isImported) == true
    if !(upperWelcome && lowerWelcome) {
        let upperTimestamp = bothImported ? upperForward!.date : upper.timestamp
        let lowerTimestamp = bothImported ? lowerForward!.date : lower.timestamp
        if abs(Int64(upperTimestamp) - Int64(lowerTimestamp)) >= Int64(rule.window) { return false }
    }

    let isChannelPeer = peerId.namespace == Namespaces.Peer.CloudChannel
    let upperChannel = isChannelPeer ? (upper.peers[peerId] as? TelegramChannel) : nil
    var useRawAuthors = false
    if let upperChannel, case let .broadcast(info) = upperChannel.info {
        useRawAuthors = info.flags.contains(.messagesShouldHaveProfiles)
    }

    let upperAttrs = BubbleMergeAttributes(upper, needSourceRef: !useRawAuthors, needInlineMarkup: true)
    let upperIncoming = bubbleEffectivelyIncoming(upper, accountPeerId: accountPeerId, channel: upperChannel, sourceAuthor: upperAttrs.sourceAuthor)
    let lowerChannel = isChannelPeer ? (lower.peers[peerId] as? TelegramChannel) : nil
    let lowerAttrs = BubbleMergeAttributes(lower, needSourceRef: !useRawAuthors, needInlineMarkup: false)
    let lowerIncoming = bubbleEffectivelyIncoming(lower, accountPeerId: accountPeerId, channel: lowerChannel, sourceAuthor: lowerAttrs.sourceAuthor)
    if !bothImported, upperIncoming != lowerIncoming { return false }

    let upperAuthorId = resolvedAuthorId(upper, useRawAuthor: useRawAuthors, sourceRefPeerId: upperAttrs.sourceRefPeerId, sourceAuthor: upperAttrs.sourceAuthor)
    let lowerAuthorId = resolvedAuthorId(lower, useRawAuthor: useRawAuthors, sourceRefPeerId: lowerAttrs.sourceRefPeerId, sourceAuthor: lowerAttrs.sourceAuthor)

    var sameAuthor = upperAuthorId == lowerAuthorId && upperIncoming == lowerIncoming
    if sameAuthor {
        let (uSrc, lSrc) = (upperAttrs.sourceAuthor, lowerAttrs.sourceAuthor)
        if let uSrc, let lSrc {
            sameAuthor = uSrc.originalAuthor == lSrc.originalAuthor && uSrc.originalAuthorName == lSrc.originalAuthorName
        } else if (uSrc == nil) != (lSrc == nil) {
            sameAuthor = false
        }
    }
    if sameAuthor, isChannelPeer,
       resolvedAnonymousAdminSignature(upperChannel, authorId: upperAuthorId, authorSignature: upperAttrs.authorSignature) !=
       resolvedAnonymousAdminSignature(lowerChannel, authorId: lowerAuthorId, authorSignature: lowerAttrs.authorSignature) {
        sameAuthor = false
    }

    guard sameImportedSender(upper, lower) ?? sameAuthor else { return false }
    if upperAttrs.hasPaidStars && lowerAttrs.hasPaidStars && upperChannel?.flags.contains(.isMonoforum) != true { return false }
    if let upperChannel, case .group = upperChannel.info, upperAuthorId == upperChannel.id, !upperIncoming { return false }
    if upperAttrs.hasInlineMarkup { return false }
    if !upper.media.isEmpty && upper.media.contains(where: { mediaBreaksBubbleMerge($0, rule: rule) }) { return false }
    if !lower.media.isEmpty && lower.media.contains(where: { mediaBreaksBubbleMerge($0, rule: rule) }) { return false }
    return true
}
