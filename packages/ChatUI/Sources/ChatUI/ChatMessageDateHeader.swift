import Foundation
import ChatCore
import ChatDrawnRows
import PlatformServices; import FoundationUtils
import TelegramCore
import Postbox
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import SwiftSignalKit




let chatDatePillDocument = ChatPresentationDocument("chat.history.date-pill", bundle: .module)

func chatDateMessageRange(timestamp: Int32, timeDifference: TimeInterval, calendar: Calendar = .current) -> (min: Int32, max: Int32)? {
    guard let interval = calendar.dateInterval(of: .day, for: Date(timeIntervalSince1970: TimeInterval(timestamp))) else {
        return nil
    }
    let lower = ceil(interval.start.timeIntervalSince1970 + timeDifference)
    let upper = ceil(interval.end.timeIntervalSince1970 + timeDifference) - 1
    guard lower > 0, upper < Double(Int32.max), lower <= upper else {
        return nil
    }
    return (Int32(lower), Int32(upper))
}

protocol ChatHistoryDateSeparator: AnyObject where Self: ChatHistoryStickItem {
    var timestamp: Int32 { get }
    var chatInteraction: ChatInteraction? { get }
    var presentation: TelegramPresentationTheme { get }
}

extension ChatHistoryDateSeparator {
    func activateDate(jumpDirectly: Bool = false, beforeCalendarOrDirectJump: () -> Void = {}) {
        guard let interaction = chatInteraction else { return }
        let mode: String
        switch interaction.mode {
        case .history: mode = "history"
        case .thread: mode = "thread"
        default: mode = "other"
        }
        let action = chatDatePillDocument.value("activate", [.record(["direct": .bool(jumpDirectly), "mode": .string(mode),
                                                                       "log": .bool(interaction.isLogInteraction), "search": .bool(interaction.isGlobalSearchMessage)])], slot: "output")?.asString
            ?? (jumpDirectly ? "direct" : "jump")
        if action == "direct" {
            beforeCalendarOrDirectJump()
        } else if action == "calendar" {
            let chatLocation = interaction.chatLocation
            if ChatNavigationHooks.shared.showCalendar(interaction, Date(timeIntervalSince1970: TimeInterval(timestamp)), beforeCalendarOrDirectJump, { [weak interaction] date in
                guard let interaction, interaction.chatLocation == chatLocation else { return }
                interaction.jumpToDate(date)
            }) {
                return
            }
        }
        if let location = messageCountLocation, case let .peer(_, _, _, _, _, minDate?, _) = location {
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(minDate)))
        } else {
            let timeDifference = interaction.mode == .scheduled ? 0 : interaction.interactionContext.timeDifference
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(timestamp) + timeDifference))
        }
    }

    var messageCountLocation: SearchMessagesLocation? {
        guard let interaction = chatInteraction, !interaction.isLogInteraction, !interaction.isGlobalSearchMessage,
              interaction.peerId.namespace != Namespaces.Peer.SecretChat, interaction.hiddenChatsFloor == nil else {
            return nil
        }
        switch interaction.mode {
        case .history, .thread:
            break
        default:
            return nil
        }
        guard let range = chatDateMessageRange(timestamp: timestamp, timeDifference: interaction.interactionContext.timeDifference) else {
            return nil
        }
        return .peer(peerId: interaction.peerId, fromId: nil, tags: nil, reactions: nil, threadId: interaction.chatLocation.threadId, minDate: range.min, maxDate: range.max)
    }
}
