import AppAnalytics
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore

final class DateSelectorPage: LoomBoundLibrary {
    private let mode: DateSelectorRequest, selectedAt: (Date, Int32?) -> Void, cancelled: (() -> Void)?, dismissed: (() -> Void)?
    private var resolved = false

    init?(_ arguments: LoomScreenArguments) {
        guard let mode: DateSelectorRequest = arguments.native("mode"), let selectedAt: (Date, Int32?) -> Void = arguments.native("selected") else { return nil }
        (self.mode, self.selectedAt, cancelled, dismissed) = (mode, selectedAt, arguments.native("cancelled"), arguments.native("dismissed"))
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        switch mode {
        case let .schedule(peerId):
            screen.title = L.scheduleController.title
            screen.meta["analytics"] = .string(AnalyticsScreen.chatScheduleMessage.rawValue)
            screen.state.merge(["mode": "schedule", "peerId": .string(String(peerId.toInt64()))]) { $1 }
        case let .date(title, doneTitle):
            (screen.title, screen.buttonTitle) = (title, doneTitle)
            screen.state["mode"] = "date"
        case let .dateAction(title, doneTitle, action, _):
            (screen.title, screen.buttonTitle) = (title, doneTitle)
            screen.state.merge(["mode": "dateAction", "action": .string(action)]) { $1 }
        case let .publishDate(title, doneTitleKey, info, action, _):
            screen.title = title
            screen.state.merge(["mode": "dateAction", "action": .string(action), "doneTitleKey": .string(doneTitleKey), "info": .string(info)]) { $1 }
        }
    }

    func finish(_ value: Value) {
        switch value {
        case "cancel":
            resolved = true
            cancelled?()
        case "action":
            switch mode {
            case let .dateAction(_, _, _, callback), let .publishDate(_, _, _, _, callback): callback()
            case .schedule, .date: break
            }
        case let .record(fields):
            let period = fields["period"]?.asInt.flatMap(Int32.init(exactly:))
            let date = fields["online"]?.isTruthy == true ? TimeInterval(scheduleWhenOnlineTimestamp) : fields["date"]?.asDouble
            guard let date else { return }
            resolved = true
            selectedAt(Date(timeIntervalSince1970: date), period)
        default: break
        }
    }

    func close() {
        guard !resolved else { return }
        resolved = true
        dismissed?()
    }
}
