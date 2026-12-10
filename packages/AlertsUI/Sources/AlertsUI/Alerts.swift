@_exported import BasicAlerts
@_exported import ModalAlerts
import Cocoa
import Foundation
import InputDataUI
import Localization
import TelegramTheme
import TelegramUtils
import TGUIKit

func makeModalAlertController(
    data: ModalAlertData,
    completion: @escaping (ModalAlertResult) -> Void,
    cancel: @escaping () -> Void = {},
    onDeinit: (() -> Void)?,
    presentation: TelegramPresentationTheme,
    layout: ModalAlertData.Layout? = nil,
    takeNewData: ((@escaping (ModalAlertData) -> Void) -> Void)? = nil
) -> ModalViewController? {
    AlertsLoomScreens.ensureRegistered()
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    var native: [String: Any] = [
        "data": data,
        "presentation": presentation,
        "completion": completion,
        "cancel": cancel,
    ]
    if let layout {
        native["layout"] = layout
    }
    if let onDeinit {
        native["onDeinit"] = onDeinit
    }
    if let takeNewData {
        native["takeNewData"] = takeNewData
    }
    return LoomScreens.modal("alerts.modal", environment: environment, native: native)
}

func presentBasicAlert(
    for window: Window,
    header: String? = "Telegram",
    info: String?,
    ok: String = translate(key: "Modal.OK", []),
    disclaimer: String? = nil,
    completion: (() -> Void)? = nil,
    onDeinit: (() -> Void)? = nil,
    presentation: TelegramPresentationTheme = theme,
    attributedInfo: NSAttributedString? = nil
) {
    var data = ModalAlertData(title: header, info: info ?? "", ok: ok, options: [], disclaimer: disclaimer)
    data.attributedInfo = attributedInfo

    showModalAlert(for: window, data: data, completion: { _ in
        completion?()
    }, onDeinit: onDeinit, presentation: presentation)
}

func presentBasicVerifyAlert(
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
    attributedInfo: NSAttributedString? = nil
) {
    ModalAlerts.verifyAlert(
        for: window,
        header: header,
        information: information,
        ok: ok,
        cancel: cancel,
        option: option,
        optionIsSelected: optionIsSelected,
        isDestructive: isDestructive,
        successHandler: successHandler,
        cancelHandler: cancelHandler,
        presentation: presentation,
        onDeinit: onDeinit,
        headerItem: nil,
        attributedInfo: attributedInfo
    )
}
