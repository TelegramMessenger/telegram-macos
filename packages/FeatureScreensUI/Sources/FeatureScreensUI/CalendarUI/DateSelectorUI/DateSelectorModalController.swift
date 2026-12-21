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

extension DateSelectorAppActions {
    static func picker(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let mode: DateSelectorMode = args.native("mode"), let selectedAt: (Date, Int32?) -> Void = args.native("selected") else { return nil }
        let cancelled: (() -> Void)? = args.native("cancelled"), dismissed: (() -> Void)? = args.native("dismissed")
        var state: [String: Value] = [:]
        let title: String, buttonTitle: String?, action: (() -> Void)?, meta: [String: Value]
        switch mode {
        case let .schedule(peerId):
            (title, buttonTitle, action) = (L.scheduleController.title, nil, nil)
            meta = ["analytics": .string(AnalyticsScreen.chatScheduleMessage.rawValue)]
            state["mode"] = "schedule"
            state["peerId"] = .string(String(peerId.toInt64()))
        case let .date(value, doneTitle):
            (title, buttonTitle, action, meta) = (value, doneTitle, nil, [:])
            state["mode"] = "date"
        case let .dateAction(value, doneTitle, doneTitleKey, item):
            (title, buttonTitle, action, meta) = (value, doneTitle, item.callback, [:])
            state["mode"] = "dateAction"
            state["action"] = .string(item.string)
            if let doneTitleKey { state["doneTitleKey"] = .string(doneTitleKey) }
        }
        var resolved = false
        return LoomScreenConfiguration(title: title, buttonTitle: buttonTitle, state: state, meta: meta, onResult: { value in
                switch value {
                case "cancel":
                    resolved = true
                    cancelled?()
                case "action": action?()
                case let .record(fields):
                    let period = fields["period"]?.asInt.flatMap(Int32.init(exactly:))
                    if fields["online"]?.isTruthy == true {
                        resolved = true
                        selectedAt(Date(timeIntervalSince1970: TimeInterval(scheduleWhenOnlineTimestamp)), period)
                    } else if let date = fields["date"]?.asDouble {
                        resolved = true
                        selectedAt(Date(timeIntervalSince1970: date), period)
                    }
                default: break
                }
            }, onClose: {
                guard !resolved else { return }
                resolved = true
                dismissed?()
            })
    }
}
