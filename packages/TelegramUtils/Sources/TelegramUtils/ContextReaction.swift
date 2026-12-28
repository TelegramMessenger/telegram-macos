import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum ContextReaction: Equatable {
    case stars(file: TelegramMediaFile, isSelected: Bool)
    case builtin(value: MessageReaction.Reaction, staticFile: TelegramMediaFile, selectFile: TelegramMediaFile, appearFile: TelegramMediaFile, isSelected: Bool)
    case custom(value: MessageReaction.Reaction, fileId: Int64, TelegramMediaFile?, isSelected: Bool)

    public var file: TelegramMediaFile? {
        switch self {
        case let .builtin(_, staticFile, _, _, _): return staticFile
        case let .custom(_, _, file, _): return file
        case let .stars(file, _): return file
        }
    }

    public var fileId: Int64 {
        if case let .custom(_, fileId, _, _) = self { return fileId }
        return file!.fileId.id
    }

    public var isSelected: Bool {
        switch self {
        case let .builtin(_, _, _, _, isSelected), let .custom(_, _, _, isSelected), let .stars(_, isSelected):
            return isSelected
        }
    }

    public var selectAnimation: Signal<TelegramMediaFile, NoError> {
        if case .custom = self { return .complete() }
        return selectedAnimation.map { .single($0) } ?? .complete()
    }

    public var selectedAnimation: TelegramMediaFile? {
        if case let .builtin(_, _, selectFile, _, _) = self { return selectFile }
        return file
    }

    public var appearAnimation: TelegramMediaFile? {
        if case let .builtin(_, _, _, appearFile, _) = self { return appearFile }
        return nil
    }

    public var value: MessageReaction.Reaction {
        switch self {
        case let .builtin(value, _, _, _, _), let .custom(value, _, _, _): return value
        case .stars: return .stars
        }
    }
}

public extension Array where Element: Equatable {
    func laid(over now: [Element], since opened: [Element]) -> [Element] {
        let kept = now.filter { contains($0) || !opened.contains($0) }
        return kept + filter { !opened.contains($0) && !kept.contains($0) }
    }
}

public extension PeerReactionSettings {
    func laid(over now: PeerReactionSettings, since opened: PeerReactionSettings) -> PeerReactionSettings {
        var allowed = allowedReactions == opened.allowedReactions ? now.allowedReactions : allowedReactions
        if case let .limited(own) = allowed, case let .limited(old) = opened.allowedReactions, case let .limited(current) = now.allowedReactions, old != current {
            let laid = own.laid(over: current, since: old)
            allowed = laid.isEmpty ? .empty : .limited(laid)
        }
        return PeerReactionSettings(allowedReactions: allowed, maxReactionCount: maxReactionCount.map { $0 == opened.maxReactionCount ? now.maxReactionCount ?? $0 : $0 },
                                    starsAllowed: starsAllowed.map { $0 == opened.starsAllowed ? now.starsAllowed ?? $0 : $0 })
    }
}
