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

    public func selectAnimation(_: any AccountContextProtocol) -> Signal<TelegramMediaFile, NoError> {
        switch self {
        case let .builtin(_, _, selectFile, _, _): return .single(selectFile)
        case let .stars(file, _): return .single(file)
        case .custom: return .complete()
        }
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
