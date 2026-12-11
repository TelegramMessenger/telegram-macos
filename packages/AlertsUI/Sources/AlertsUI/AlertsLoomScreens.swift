import BasicAlerts
import CoreGraphics
import Foundation
import InputDataUI
import LoomCore
import ModalAlerts
import TelegramTheme
import TGUIKit

public enum AlertsLoomScreens {
    public static var loomBundle: Bundle { .module }
    public static var confirmLockdownActionHandler: ((Window, String, String, String, Bool, @escaping (Bool) -> Void) -> Void)? {
        get { LockdownConfirmationEntry.handler }
        set { LockdownConfirmationEntry.handler = newValue }
    }

    public static func register() {
        ModalAlertPresenter.install(ModalAlertPresenter(
            loomBundle: .module,
            makeController: { data, completion, cancel, onDeinit, presentation, layout, takeNewData in
                makeModalAlertController(
                    data: data,
                    completion: completion,
                    cancel: cancel,
                    onDeinit: onDeinit,
                    presentation: presentation,
                    layout: layout,
                    takeNewData: takeNewData
                )
            }
        ))
        BasicAlertsPresenter.install(BasicAlertsPresenter(
            showAlert: { window, header, info, ok, disclaimer, completion, onDeinit, presentation, attributedInfo in
                presentBasicAlert(
                    for: window,
                    header: header,
                    info: info,
                    ok: ok,
                    disclaimer: disclaimer,
                    completion: completion,
                    onDeinit: onDeinit,
                    presentation: presentation,
                    attributedInfo: attributedInfo
                )
            },
            showVerifyAlert: { window, header, information, ok, cancel, option, optionIsSelected, isDestructive, successHandler, cancelHandler, presentation, onDeinit, attributedInfo in
                presentBasicVerifyAlert(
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
                    attributedInfo: attributedInfo
                )
            }
        ))
        LoomScreenRegistry.registerScreen("alerts.progress_modal", bundle: .module) { _, arguments in
            guard let session = arguments.native("session", as: ProgressModalLoomLibrary.Session.self) else {
                return nil
            }
            let screen = ProgressModalLoomLibrary.make(session: session)
            return LoomScreenConfiguration(
                libraries: screen.libraries,
                images: screen.images,
                hostTextRegistry: session.hostText,
                onClose: screen.onClose
            )
        }
        LoomScreenRegistry.registerScreen("alerts.modal", bundle: .module) { _, arguments in
            guard let data = arguments.native("data", as: ModalAlertData.self) else {
                return nil
            }
            let presentation = arguments.native("presentation", as: TelegramPresentationTheme.self) ?? theme
            let layout = arguments.native("layout", as: ModalAlertData.Layout.self)
            let takeNewData = arguments.native("takeNewData", as: ((@escaping (ModalAlertData) -> Void) -> Void).self)
            let onDeinit = arguments.native("onDeinit", as: (() -> Void).self)
            let completion = arguments.native("completion", as: ((ModalAlertResult) -> Void).self) ?? { _ in }
            let cancel = arguments.native("cancel", as: (() -> Void).self) ?? {}
            let screen = ModalAlertLoomLibrary.make(
                data: data,
                presentation: presentation,
                layout: layout,
                takeNewData: takeNewData,
                onDeinit: onDeinit
            )
            var meta = screen.meta
            if layout?.usesFullHeaderInset == true {
                meta["headerContentInset"] = .int(56)
            }
            return LoomScreenConfiguration(
                account: screen.account,
                title: data.title ?? "",
                libraries: screen.libraries,
                media: screen.media,
                mediaMeasure: screen.mediaMeasure,
                images: screen.images,
                presentation: screen.chromePresentation,
                meta: meta,
                onResult: { ModalAlertLoomLibrary.deliverResult($0, field: screen.field(), completion: completion, cancel: cancel) },
                onClose: screen.onClose
            )
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("alerts.modal") == nil
            || LoomScreenRegistry.entry("alerts.progress_modal") == nil {
            register()
        }
    }
}
