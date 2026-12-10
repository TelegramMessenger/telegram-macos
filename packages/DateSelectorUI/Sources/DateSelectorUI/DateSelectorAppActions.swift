import AppAnalytics
import Foundation
import FeatureNavigation
import InputDataUI
import TelegramContext
import TGUIKit

public enum DateSelectorAppActions {
    public static func install() {
        AppActions.register(.featureSelectDate) { context, input in
            let (window, defaultDate, repeatPeriod, request, analyticsContext, selectedAt, cancelled, dismissed) = input
            if let analyticsContext {
                let presentation = analyticsContext.beginPresentation()
                guard let controller = makeFeatureDateSelector(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: request, selectedAt: selectedAt, cancelled: cancelled ?? {}, dismissed: dismissed ?? {}) else {
                    presentation.end()
                    return
                }
                controller.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    presentation.end()
                }
                showModal(with: controller, for: window)
            } else {
                guard let controller = makeFeatureDateSelector(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: request, selectedAt: selectedAt) else { return }
                showModal(with: controller, for: window)
            }
        }
        AppActions.register(.featureSelectTimeRange) { context, input in
            if let controller = TimeRangeSelectorController(context: context, from: input.1, to: input.2, title: input.3, ok: input.4, fromString: input.5, toString: input.6, updatedValue: input.7) {
                showModal(with: controller, for: input.0)
            }
        }
    }
}

private func makeFeatureDateSelector(context: any AccountContextProtocol, defaultDate: Date?, repeatPeriod: Int32?, request: DateSelectorRequest, selectedAt: @escaping (Date, Int32?) -> Void, cancelled: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) -> ModalViewController? {
    let mode = DateSelectorMode(request)
    if let defaultDate {
        return DateSelectorModalController(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, mode: mode, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
    }
    return DateSelectorModalController(context: context, repeatPeriod: repeatPeriod, mode: mode, selectedAt: selectedAt, cancelled: cancelled, dismissed: dismissed)
}

extension DateSelectorMode {
    init(_ request: DateSelectorRequest) {
        switch request {
        case let .schedule(peerId):
            self = .schedule(peerId)
        case let .date(title, doneTitle):
            self = .date(title: title, doneTitle: doneTitle)
        }
    }
}
