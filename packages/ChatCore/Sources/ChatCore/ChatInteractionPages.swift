import AppAnalytics
import Foundation
import HiddenChats
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore

public extension ChatInteraction {
    func showCalendar(at current: Date, before: () -> Void = {}, select: @escaping (Date) -> Void) -> Bool {
        let context = interactionContext, threadId = chatLocation.threadId
        let hideHistory = threadId != nil || peerId.namespace == Namespaces.Peer.SecretChat || HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId)
        var state: [String: Value] = ["peerId": .string(hideHistory ? "" : String(peerId.toInt64())), "initialDate": .int(Int(current.timeIntervalSince1970)), "canSelectInitially": .bool(!hideHistory && peerId.namespace == Namespaces.Peer.CloudUser)]
        if LoomSkinHost.token("chatDateCalendar", screen: "calendar.modal") == 1 {
            let range = calendarBounds()
            if let first = range.first { state["earliest"] = .int(Int(Double(first) - context.timeDifference)) }
            if let last = range.last { state["latest"] = .int(Int(Double(last) - context.timeDifference)) }
        }
        guard let calendar = LoomScreens.modal("calendar.modal", context: context, state: state, onResult: { if let seconds = $0.asInt { select(Date(timeIntervalSince1970: TimeInterval(seconds))) } }) else { return false }
        before()
        return LoomScreens.present(calendar, for: context.window)
    }

    func showLocationPicker(morphRegion: (() -> ModalMorphRegion?)?) {
        LoomScreens.present(LoomScreens.modal("location.picker", context: interactionContext, native: ["interaction": self, "analyticsContext": captureAnalyticsContext()]), for: interactionContext.window, morphRegion: morphRegion)
    }

    func selectLocation(analyticsContext: AnalyticsContext, _ select: @escaping (TelegramMediaMap) -> Void) {
        let context = interactionContext
        withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            let selected: (TelegramMediaMap) -> Void = { map in
                withChatPresentation(context, context.peerId, inherited: origin) { _ in select(map) }
            }
            LoomScreens.present("location.picker", context: context, state: ["destination": "select"], native: ["interaction": self, "analyticsContext": origin, "select": selected], window: context.window)
        }
    }
}
