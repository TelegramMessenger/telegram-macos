import BasicAlerts
import Cocoa
import Foundation
import Localization
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TGUIKit

public func verifyAlert(
    for window: Window,
    header: String = appName,
    information: String? = nil,
    ok: String = translate(key: "Alert.OK", []),
    cancel: String = translate(key: "Alert.Cancel", []),
    option: String? = nil,
    optionIsSelected: Bool? = true,
    isDestructive: Bool = false,
    successHandler: @escaping (ConfirmResult) -> Void,
    cancelHandler: @escaping () -> Void = {},
    presentation: TelegramPresentationTheme = theme,
    onDeinit: @escaping () -> Void = {},
    headerItem: ModalAlertData.Header?,
    attributedInfo: NSAttributedString? = nil
) {
    var options: [ModalAlertData.Option] = []

    if let string = option, optionIsSelected != nil {
        options.append(.init(string: string, isSelected: optionIsSelected == true))
    }
    let mode: ModalAlertData.Mode
    if let option = option, optionIsSelected == nil {
        mode = .confirm(text: option, isThird: true)
    } else {
        mode = .confirm(text: cancel, isThird: false)
    }

    var data: ModalAlertData = .init(title: header, info: information ?? "", description: nil, ok: ok, options: options, mode: mode, header: headerItem)
    data.isDestructive = isDestructive
    data.attributedInfo = attributedInfo

    showModalAlert(for: window, data: data, completion: { result in
        if result.selected.isEmpty {
            successHandler(.basic)
        } else {
            if result.selected[0] == true {
                successHandler(.thrid)
            } else {
                successHandler(.basic)
            }
        }
    }, cancel: cancelHandler, onDeinit: onDeinit, presentation: presentation)
}

public func verifyAlertSignal(
    for window: Window,
    header: String = appName,
    information: String? = nil,
    ok: String = translate(key: "Alert.OK", []),
    cancel: String = translate(key: "Alert.Cancel", []),
    option: String? = nil,
    optionIsSelected: Bool = true,
    presentation: TelegramPresentationTheme = theme,
    headerItem: ModalAlertData.Header?,
    completeWhenDismissed: Bool = false
) -> Signal<ConfirmResult?, NoError> {
    let value: ValuePromise<ConfirmResult?> = ValuePromise(ignoreRepeated: true)
    let dismissed = DisposableSet()

    verifyAlert(for: window, header: header, information: information, ok: ok, cancel: cancel, option: option, optionIsSelected: optionIsSelected, successHandler: { response in
        value.set(response)
    }, cancelHandler: {
        value.set(nil)
    }, presentation: presentation, onDeinit: {
        dismissed.dispose()
    }, headerItem: headerItem)

    let result = value.get() |> take(1)

    if completeWhenDismissed {
        return Signal { subscriber in
            let disposable = result.start(next: { response in
                subscriber.putNext(response)
            }, completed: {
                subscriber.putCompletion()
            })
            dismissed.add(ActionDisposable {
                disposable.dispose()
                subscriber.putCompletion()
            })
            return disposable
        }
    }

    return result
}
