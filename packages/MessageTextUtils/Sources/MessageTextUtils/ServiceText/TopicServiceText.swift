import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

extension ServiceTextContext {
    func topicText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case let .topicEdited(components):
            var fileId: Int64?
            if let component = components.first {
                switch component {
                case let .title(title):
                    if authorId == accountPeerId {
                        text = L.chat.serviceGroupTopicEditedYouTitle(title)
                    } else {
                        text = L.chat.serviceGroupTopicEditedTitle(authorName, title)
                    }
                case let .iconFileId(iconFileId):
                    fileId = iconFileId
                    if let iconFileId = iconFileId {
                        if authorId == accountPeerId {
                            text = L.chat.serviceGroupTopicEditedYouIcon("~~\(iconFileId)~~")
                        } else {
                            text = L.chat.serviceGroupTopicEditedIcon(authorName, "~~\(iconFileId)~~")
                        }
                    } else {
                        if authorId == accountPeerId {
                            text = L.chat.serviceGroupTopicEditedYouIconRemoved
                        } else {
                            text = L.chat.serviceGroupTopicEditedIconRemoved(authorName)
                        }
                    }
                case let .isClosed(closed):
                    if authorId == accountPeerId {
                        if closed {
                            text = L.chat.serviceGroupTopicEditedYouPaused
                        } else {
                            text = L.chat.serviceGroupTopicEditedYouResumed
                        }
                    } else {
                        if closed {
                            text = L.chat.serviceGroupTopicEditedPaused(authorName)
                        } else {
                            text = L.chat.serviceGroupTopicEditedResumed(authorName)
                        }
                    }
                case let .isHidden(isHidden):
                    if authorId == accountPeerId {
                        if isHidden {
                            text = L.chat.serviceGroupTopicEditedYouHided
                        } else {
                            text = L.chat.serviceGroupTopicEditedYouUnhided
                        }
                    } else {
                        if isHidden {
                            text = L.chat.serviceGroupTopicEditedHided(authorName)
                        } else {
                            text = L.chat.serviceGroupTopicEditedUnhided(authorName)
                        }
                    }
                }
            } else {
                var title: String = ""
                for component in components {
                    switch component {
                    case let .title(value):
                        title = value.prefixWithDots(30)
                    case .iconFileId:
                        break
                    case .isClosed:
                        break
                    case .isHidden:
                        break
                    }
                }
                if let fileId = fileId {
                    if authorId == accountPeerId {
                        text = L.chat.serviceGroupTopicEditedYouMixed("~~\(fileId)~~", title)
                    } else {
                        text = L.chat.serviceGroupTopicEditedMixed(authorName, "~~\(fileId)~~", title)
                    }
                } else {
                    if authorId == accountPeerId {
                        text = L.chat.serviceGroupTopicEditedYouTitle(title)
                    } else {
                        text = L.chat.serviceGroupTopicEditedTitle(authorName, title)
                    }
                }
            }
            let range = text.nsstring.range(of: "~~\(fileId ?? 0)~~")
            if range.location != NSNotFound, let fileId = fileId {
                entities.append(.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: fileId)))
            }
        case let .topicCreated(title, _, iconFileId):
            let iconText: String?
            if let iconFileId = iconFileId {
                iconText = "~~\(iconFileId)~~"
            } else {
                iconText = nil
            }
            if let iconText = iconText {
                text = L.chat.serviceGroupTopicCreatedIcon(iconText, title)
            } else {
                text = L.chat.serviceGroupTopicCreated(title)
            }
            if let iconText = iconText, let iconFileId = iconFileId {
                let range = text.nsstring.range(of: iconText)
                if range.location != NSNotFound {
                    entities.append(.init(range: range.lowerBound ..< range.upperBound, type: .CustomEmoji(stickerPack: nil, fileId: iconFileId)))
                }
            }
        default:
            break
        }
        return (text, entities)
    }
}
