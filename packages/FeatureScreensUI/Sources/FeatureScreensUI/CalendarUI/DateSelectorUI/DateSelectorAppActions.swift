import Foundation
import FeatureNavigation
import InputDataUI
import TelegramContext

public enum DateSelectorAppActions {
    public static func install() {
        LoomScreenRegistry.registerScreen("app.date_picker", bundle: .module, requiresAccount: true, make: picker)
        AppActions.register(.featureSelectDate) { context, input in
            let (window, defaultDate, repeatPeriod, request, analyticsContext, selectedAt, cancelled, dismissed) = input
            let presentation = analyticsContext?.beginPresentation()
            guard let controller = LoomScreens.modal("app.date_picker", context: context, state: ["start": defaultDate.map { .double($0.timeIntervalSince1970) } ?? .null, "period": repeatPeriod.map { .int(Int($0)) } ?? .null],
                native: ["mode": DateSelectorMode(request), "selected": selectedAt, "cancelled": (analyticsContext == nil ? nil : cancelled) as Any, "dismissed": (analyticsContext == nil ? nil : dismissed) as Any]) else {
                presentation?.end()
                return
            }
            if let analyticsContext, let presentation {
                controller.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    presentation.end()
                }
            }
            LoomScreens.present(controller, for: window)
        }
        LoomScreenRegistry.register("app.time_range_picker", bundle: .module)
    }
}

extension DateSelectorMode {
    init(_ request: DateSelectorRequest) {
        switch request {
        case let .schedule(peerId): self = .schedule(peerId)
        case let .dateAction(title, doneTitle, action, callback):
            self = .dateAction(title: title, doneTitle: doneTitle, action: .init(string: action, callback: callback))
        case let .date(title, doneTitle): self = .date(title: title, doneTitle: doneTitle)
        }
    }
}
