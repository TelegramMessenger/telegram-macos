import Cocoa
import TelegramCore
import IdentifiedEquatable

import Postbox
import TelegramUtils

public struct ChatInputCommand: Equatable {
    public let peer: EnginePeer
    public let command: BotCommand

    public init(peer: EnginePeer, command: BotCommand) {
        self.peer = peer
        self.command = command
    }
}

public enum ChatPresentationInputQueryResult: ValueEquatable {
    case hashtags(String, [String], EnginePeer?)
    case mentions([Peer])
    case commands([ChatInputCommand])
    case shortcut([ShortcutMessageList.Item], String)
    case stickers([FoundStickerItem])
    case emoji([String], [TelegramMediaFile], Bool)
    case searchMessages(([Message], SearchMessagesState?, (SearchMessagesState?)-> Void), [Peer], String)
    case contextRequestResult(Peer, ChatContextResultCollection?)
    
    public func isValueEqual(to rhs: ChatPresentationInputQueryResult) -> Bool {
        let lhs = self
        switch lhs {
        case let .hashtags(query, list, peer):
            if case .hashtags(query, list, peer) = rhs {
                return true
            } else {
                return false
            }
        case let .shortcut(results, query):
            if case .shortcut(results, query) = rhs {
                return true
            } else {
                return false
            }
        case let .stickers(lhsResults):
            if case let .stickers(rhsResults) = rhs {
                return lhsResults == rhsResults
            } else {
                return false
            }
        case let .emoji(lhsResults, lhsAnimated, lhsFirstWord):
            if case let .emoji(rhsResults, rhsAnimated, rhsFirstWord) = rhs {
                return lhsResults == rhsResults && lhsFirstWord == rhsFirstWord && lhsAnimated == rhsAnimated
            } else {
                return false
            }
        case let .searchMessages(lhsMessages, lhsPeers, lhsSearchText):
            if case let .searchMessages(rhsMessages, rhsPeers, rhsSearchText) = rhs {
                if lhsPeers.count == rhsPeers.count {
                    for i in 0 ..< rhsPeers.count {
                        if !lhsPeers[i].isEqual(rhsPeers[i]) {
                            return false
                        }
                    }
                } else {
                    return false
                }
                if lhsMessages.0.count == rhsMessages.0.count {
                    for i in 0 ..< lhsMessages.0.count {
                        if !isEqualMessages(lhsMessages.0[i], rhsMessages.0[i]) {
                            return false
                        }
                    }
                    return lhsSearchText == rhsSearchText && lhsMessages.1 == rhsMessages.1
                } else {
                    return false
                }
            } else {
                return false
            }
        case let .mentions(lhsPeers):
            if case let .mentions(rhsPeers) = rhs {
                if lhsPeers.count != rhsPeers.count {
                    return false
                } else {
                    for i in 0 ..< lhsPeers.count {
                        if !lhsPeers[i].isEqual(rhsPeers[i]) {
                            return false
                        }
                    }
                    return true
                }
            } else {
                return false
            }
        case let .commands(lhsCommands):
            if case let .commands(rhsCommands) = rhs {
                if lhsCommands != rhsCommands {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .contextRequestResult(lhsPeer, lhsCollection):
            if case let .contextRequestResult(rhsPeer, rhsCollection) = rhs {
                if !lhsPeer.isEqual(rhsPeer) {
                    return false
                }
                if lhsCollection != rhsCollection {
                    return false
                }
                return true
            } else {
                return false
            }
        }
    }
}
