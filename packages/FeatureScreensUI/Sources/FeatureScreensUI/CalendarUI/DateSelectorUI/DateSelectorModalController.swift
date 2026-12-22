import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore

public enum DateSelectorMode {
    public struct Action {
        public var string: String, callback: () -> Void
        public init(string: String, callback: @escaping () -> Void) { (self.string, self.callback) = (string, callback) }
    }
    case schedule(PeerId)
    case date(title: String, doneTitle: String)
    case dateAction(title: String, doneTitle: String? = nil, doneTitleKey: String? = nil, action: Action)
}

final class DateSelectorPage: LoomBoundLibrary {
    private let mode: DateSelectorMode, selectedAt: (Date, Int32?) -> Void, cancelled: (() -> Void)?, dismissed: (() -> Void)?
    private var resolved = false

    init?(_ arguments: LoomScreenArguments) {
        guard let mode: DateSelectorMode = arguments.native("mode"), let selectedAt: (Date, Int32?) -> Void = arguments.native("selected") else { return nil }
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
        case let .dateAction(title, doneTitle, doneTitleKey, action):
            (screen.title, screen.buttonTitle) = (title, doneTitle)
            screen.state.merge(["mode": "dateAction", "action": .string(action.string)]) { $1 }
            if let doneTitleKey { screen.state["doneTitleKey"] = .string(doneTitleKey) }
        }
    }

    func finish(_ value: Value) {
        switch value {
        case "cancel":
            resolved = true
            cancelled?()
        case "action": if case let .dateAction(_, _, _, action) = mode { action.callback() }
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
