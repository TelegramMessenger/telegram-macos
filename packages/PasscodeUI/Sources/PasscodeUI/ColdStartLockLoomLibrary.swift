import Cocoa
import TGUIKit
import TelegramTheme
import SwiftSignalKit
import BuildConfig
import InputDataUI
import LoomCore
import LoomUI

public func ColdStartPasslockController(status: AppEncryptionStatus, passcode: AppPasscodeState, checkNextValue: @escaping (String) -> AppEncryptionStatus, retry: @escaping () -> AppEncryptionStatus, passcodeState: @escaping () -> AppPasscodeState, quit: @escaping () -> Void = { NSApp.terminate(nil) }, logoutImpl:@escaping()->Signal<Bool, NoError>) -> ModalViewController? {
    PasscodeLoomScreens.ensureRegistered()
    guard let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return nil }
    let lock = ColdStartLock(status: status, passcode: passcode, checkNextValue: checkNextValue, retry: retry, passcodeState: passcodeState, quit: quit, logoutImpl: logoutImpl)
    return LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": lock])
}

protocol PasscodeLockSession: AnyObject {
    var lockModel: ColdStartLockModel { get }
    var windowProvider: () -> Window? { get set }
    var closeImpl: () -> Void { get set }
    func start()
    func disappear()
}

extension ColdStartLock: PasscodeLockSession {}

enum ColdStartLockLoomLibrary {
    static func make(_ lock: PasscodeLockSession) -> LoomLibraries {
        let libraries = ColdStartLockLoomBridge.make(model: lock.lockModel, attach: { origin in
            let origin = origin as? NSView
            lock.windowProvider = { [weak origin] in origin?.window as? Window }
            lock.closeImpl = { [weak origin] in
                origin.flatMap { LoomScreenController.owner(of: $0) }?.finish(.null)
            }
        }, start: {
            lock.start()
        })
        libraries.implementSource("coldStartLock.appearance") { _, _, update in
            update(appearance(theme))
            let disposable = (appearanceSignal |> map { appearance($0.presentation) } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { value in
                update(value)
            })
            return { disposable.dispose() }
        }
        return libraries
    }

    static func appearance(_ theme: TelegramPresentationTheme) -> Value {
        return appearance(bubbled: theme.bubbled, serviceLink: serviceLink(theme))
    }

    static func appearance(bubbled: Bool, serviceLink: Bool = true) -> Value {
        return .record(["bubbled": .bool(bubbled), "serviceLink": .bool(serviceLink)])
    }

    static func serviceLink(_ theme: TelegramPresentationTheme) -> Bool {
        switch theme.controllerBackgroundMode {
        case .gradient, .background:
            return true
        default:
            return theme.chatBackground != theme.chatServiceItemColor
        }
    }
}
