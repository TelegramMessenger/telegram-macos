import Cocoa
import AppAnalytics
import CalendarUtils
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public extension AppAction where Input == (Date, Bool, Date?, (Date) -> Void), Output == ViewController? {
    static var dateSelectorMakeCalendarPicker: Self { .init("dateSelector.makeCalendarPicker") }
}

final class DateSelectorLoomLibrary {
    let libraries: LoomLibraries
    let title: String
    let buttonTitle: String?
    let state: [String: Value]
    let meta: [String: Value]
    private let selectedAt: (Date, Int32?) -> Void
    private let cancelled: () -> Void
    private let dismissed: () -> Void
    private let action: (() -> Void)?
    private var resolved = false

    init(context: any AccountContextProtocol, mode: DateSelectorMode, defaultDate: Date, repeatPeriod: Int32?, infoText: String?, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void, dismissed: @escaping () -> Void) {
        self.selectedAt = selectedAt
        self.cancelled = cancelled
        self.dismissed = dismissed
        var state: [String: Value] = [
            "start": .double(defaultDate.timeIntervalSince1970),
            "period": repeatPeriod.map { .int(Int($0)) } ?? .null,
            "info": .string(infoText ?? ""),
        ]
        switch mode {
        case .schedule:
            title = L.scheduleController.title
            buttonTitle = nil
            action = nil
            meta = ["analytics": .string(AnalyticsScreen.chatScheduleMessage.rawValue)]
            state["mode"] = "schedule"
            state["hasSeconds"] = false
        case let .date(value, doneTitle):
            title = value
            buttonTitle = doneTitle
            action = nil
            meta = [:]
            state["mode"] = "date"
            state["hasSeconds"] = true
        case let .dateAction(value, done, action):
            title = value
            buttonTitle = done(defaultDate)
            self.action = action.callback
            meta = [:]
            state["mode"] = "dateAction"
            state["hasSeconds"] = true
            state["action"] = .string(action.string)
        }
        self.state = state
        let libraries = LoomTelegramLibraries.registry()
        DateSelectorLoomFunctions.implement(libraries, context: context)
        libraries.implement("dateSelector.doneTitle") { args in
            guard case let .dateAction(_, done, _) = mode, let seconds = args.first?.asDouble else { return .null }
            return .string(done(Date(timeIntervalSince1970: seconds)))
        }
        libraries.implementSource("dateSelector.sendWhenOnline") { _, _, update in
            guard case let .schedule(peerId) = mode else {
                update(.bool(false))
                return {}
            }
            let presence = context.account.postbox.transaction {
                $0.getPeerPresence(peerId: peerId) as? TelegramUserPresence
            } |> deliverOnMainQueue
            let disposable = presence.start(next: { presence in
                var online = false
                if case .present = presence?.status {
                    online = peerId != context.peerId
                }
                update(.bool(online))
            })
            return { disposable.dispose() }
        }
        self.libraries = libraries
    }

    static func moment(_ date: Date, time: Bool = true) -> Value {
        var t = time_t(date.timeIntervalSince1970)
        var info = tm()
        localtime_r(&t, &info)
        var fields: [String: Value] = [
            "start": .int(Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970)),
            "title": .string(DateSelectorUtil.formatDay(date)),
            "today": .bool(CalendarUtils.isSameDate(Date(), date: date, checkDay: true)),
            "hours": .int(Int(info.tm_hour)),
            "minutes": .int(Int(info.tm_min)),
            "seconds": .int(Int(info.tm_sec)),
        ]
        if time {
            fields["time"] = .string(DateSelectorUtil.shortFormatTime(date))
        }
        return .record(fields)
    }

    func finish(_ value: Value) {
        switch value {
        case "cancel":
            resolved = true
            cancelled()
        case "action":
            action?()
        case let .record(fields):
            let period = fields["period"]?.asInt.flatMap(Int32.init(exactly:))
            if fields["online"]?.isTruthy == true {
                resolved = true
                selectedAt(Date(timeIntervalSince1970: TimeInterval(scheduleWhenOnlineTimestamp)), period)
            } else if let date = fields["date"]?.asDouble {
                resolved = true
                selectedAt(Date(timeIntervalSince1970: date), period)
            }
        default:
            break
        }
    }

    func closed() {
        guard !resolved else { return }
        resolved = true
        dismissed()
    }
}

public enum DateSelectorLoomFunctions {
    public static func implement(_ libraries: LoomLibraries, context: (any AccountContextProtocol)?, futureDays: Int? = nil, formatsTime: Bool = true) {
        let calendar = DateSelectorCalendarPopover()
        libraries.implement("dateSelector.moment") { args in
            guard let seconds = args.first?.asDouble else { return .null }
            return DateSelectorLoomLibrary.moment(Date(timeIntervalSince1970: seconds), time: formatsTime)
        }
        libraries.implement("dateSelector.now") { _ in
            .double(Date().timeIntervalSince1970)
        }
        libraries.implementAction("dateSelector.pickDay") { [weak context] args, call in
            guard args.count == 3, let context, let view = call.origin as? LoomView, let anchor = view.element(id: args[1].text) else { return }
            let current = args[2].asDouble.map { Date(timeIntervalSince1970: $0) } ?? Date()
            let analyticsContext = LoomScreenController.owner(of: view)?.hostModal?.analyticsContext
            calendar.show(in: view, at: view.rect(of: anchor), context: context, current: current, onlyFuture: true, limitedBy: futureDays.map { Date(timeIntervalSinceNow: TimeInterval($0) * 24 * 60 * 60) }, analyticsContext: analyticsContext) { date in
                call.send(args[0].text, [.int(Int(date.timeIntervalSince1970))])
            }
        }
    }
}

private final class DateSelectorCalendarAnchor: Control {
    override func mouseInside() -> Bool {
        guard let window else { return false }
        return NSPointInRect(convert(window.mouseLocationOutsideOfEventStream, from: nil), bounds)
    }
}

private final class DateSelectorCalendarPopover {
    private weak var anchor: Control?

    func show(in view: LoomView, at rect: CGRect, context: any AccountContextProtocol, current: Date, onlyFuture: Bool, limitedBy: Date?, analyticsContext: AnalyticsContext?, select: @escaping (Date) -> Void) {
        guard let window = view.window as? Window, !hasPopover(window) else { return }
        guard let controller = AppActions.perform(.dateSelectorMakeCalendarPicker, context, (current, onlyFuture, limitedBy, select)) ?? nil else { return }
        controller.analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
        let anchor = self.anchor ?? DateSelectorCalendarAnchor(frame: rect)
        if anchor.superview !== view {
            anchor.userInteractionEnabled = false
            anchor.isEventLess = true
            view.addSubview(anchor)
            self.anchor = anchor
        }
        anchor.frame = rect
        showPopover(for: anchor, with: controller, edge: .maxY, inset: NSMakePoint(-8, -60))
    }
}
