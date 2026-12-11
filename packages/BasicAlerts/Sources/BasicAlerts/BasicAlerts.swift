import Cocoa
import Foundation
import Localization
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum ConfirmResult {
    case thrid
    case basic
}

public struct BasicAlertsPresenter {
    public typealias AlertHandler = (
        _ window: Window,
        _ header: String?,
        _ info: String?,
        _ ok: String,
        _ disclaimer: String?,
        _ completion: (() -> Void)?,
        _ onDeinit: (() -> Void)?,
        _ presentation: TelegramPresentationTheme,
        _ attributedInfo: NSAttributedString?
    ) -> Void

    public typealias VerifyAlertHandler = (
        _ window: Window,
        _ header: String,
        _ information: String?,
        _ ok: String,
        _ cancel: String,
        _ option: String?,
        _ optionIsSelected: Bool?,
        _ isDestructive: Bool,
        _ successHandler: @escaping (ConfirmResult) -> Void,
        _ cancelHandler: @escaping () -> Void,
        _ presentation: TelegramPresentationTheme,
        _ onDeinit: @escaping () -> Void,
        _ attributedInfo: NSAttributedString?
    ) -> Void

    public let showAlert: AlertHandler
    public let showVerifyAlert: VerifyAlertHandler

    public init(showAlert: @escaping AlertHandler, showVerifyAlert: @escaping VerifyAlertHandler) {
        self.showAlert = showAlert
        self.showVerifyAlert = showVerifyAlert
    }

    private static var installed: BasicAlertsPresenter?

    public static var isInstalled: Bool {
        installed != nil
    }

    public static var shared: BasicAlertsPresenter {
        guard let presenter = installed else {
            fatalError("BasicAlertsPresenter.install must be called before basic alerts are shown")
        }
        return presenter
    }

    public static func install(_ presenter: BasicAlertsPresenter) {
        installed = presenter
    }
}

public func alert(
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
    BasicAlertsPresenter.shared.showAlert(window, header, info, ok, disclaimer, completion, onDeinit, presentation, attributedInfo)
}

public func verifyAlert_button(
    for window: Window,
    header: String = appName,
    information: String?,
    ok: String = translate(key: "Alert.OK", []),
    cancel: String = translate(key: "Alert.Cancel", []),
    option: String? = nil,
    successHandler: @escaping (ConfirmResult) -> Void,
    cancelHandler: @escaping () -> Void = {},
    presentation: TelegramPresentationTheme = theme,
    onDeinit: @escaping () -> Void = {},
    attributedInfo: NSAttributedString? = nil
) {
    verifyAlert(for: window, header: header, information: information, ok: ok, cancel: cancel, option: option, optionIsSelected: nil, successHandler: successHandler, cancelHandler: cancelHandler, presentation: presentation, onDeinit: onDeinit, attributedInfo: attributedInfo)
}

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
    attributedInfo: NSAttributedString? = nil
) {
    BasicAlertsPresenter.shared.showVerifyAlert(window, header, information, ok, cancel, option, optionIsSelected, isDestructive, successHandler, cancelHandler, presentation, onDeinit, attributedInfo)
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
    })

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
