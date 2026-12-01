import Cocoa
import SwiftSignalKit
import TelegramCore

import TGUIKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import Localization
import AppAnalytics

public enum InputPasswordValueError {
    case generic
    case wrong
    case custom(String)
}


private struct InputPasswordState : Equatable {
    public let error: InputDataValueError?
    public let value: InputDataValue
    public let isLoading: Bool
    public init(value: InputDataValue, error: InputDataValueError?, isLoading: Bool) {
        self.value = value
        self.error = error
        self.isLoading = isLoading
    }
    
    public func withUpdatedError(_ error: InputDataValueError?) -> InputPasswordState {
        return InputPasswordState(value: self.value, error: error, isLoading: self.isLoading)
    }
    public func withUpdatedValue(_ value: InputDataValue) -> InputPasswordState {
        return InputPasswordState(value: value, error: self.error, isLoading: self.isLoading)
    }
    public func withUpdatedLoading(_ isLoading: Bool) -> InputPasswordState {
        return InputPasswordState(value: self.value, error: self.error, isLoading: isLoading)
    }
}

private let _id_input_pwd:InputDataIdentifier = InputDataIdentifier("_id_input_pwd")

private func inputPasswordEntries(state: InputPasswordState, desc:String) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    var sectionId:Int32 = 0
    var index:Int32 = 0
    
    entries.append(.sectionId(sectionId, type: .customModern(10)))
    sectionId += 1
    
    
    entries.append(.input(sectionId: sectionId, index: index, value: state.value, error: state.error, identifier: _id_input_pwd, mode: .secure, data: InputDataRowData(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().inputPasswordControllerPlaceholder, filter: { $0 }, limit: 255))
    index += 1
    
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(desc), data: InputDataGeneralTextData(detectBold: false, viewType: .textBottomItem)))
    index += 1
    
    entries.append(.sectionId(sectionId, type: .customModern(20)))
    sectionId += 1
    
    return entries
}

private func makeInputPasswordForm(context: any AccountContextProtocol, title: String, desc: String, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>, completed: @escaping () -> Void) -> InputDataController {

    let initialState: InputPasswordState = InputPasswordState(value: .string(nil), error: nil, isLoading: false)
    let stateValue: Atomic<InputPasswordState> = Atomic(value: initialState)
    let statePromise:ValuePromise<InputPasswordState> = ValuePromise(initialState, ignoreRepeated: true)
    
    let updateState:(_ f:(InputPasswordState)->InputPasswordState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    
    let dataSignal = statePromise.get() |> map { state in
        return inputPasswordEntries(state: state, desc: desc)
    } |> map { entries in
        return InputDataSignalValue(entries: entries)
    }
    
    let checkPassword = MetaDisposable()
    
    let controller = InputDataController(dataSignal: dataSignal, title: title, validateData: { data in
        return .fail(.doSomething { f in
            if let pwd = data[_id_input_pwd]?.stringValue, !stateValue.with({$0.isLoading}) {
                updateState {
                    return $0.withUpdatedLoading(true)
                }
                checkPassword.set(showModalProgress(signal: checker(pwd), for: context.window).start(error: { error in
                    let text: String
                    switch error {
                    case .wrong:
                        text = strings().inputPasswordControllerErrorWrongPassword
                    case let .custom(value):
                        text = value
                    case .generic:
                        text = strings().unknownError
                    }
                    updateState {
                        return $0.withUpdatedLoading(false).withUpdatedError(InputDataValueError(description: text, target: .data))
                    }
                    f(.fail(.fields([_id_input_pwd : .shake])))
                }, completed: {
                    updateState {
                        return $0.withUpdatedLoading(false)
                    }
                    completed()
                }))
            }
        })
    }, updateDatas: { data in
        updateState {
            return $0.withUpdatedValue(data[_id_input_pwd]!).withUpdatedError(nil)
        }
        return .fail(.none)
    }, afterDisappear: {
        checkPassword.dispose()
    }, hasDone: true)
    controller.analyticsScreen = .appPasswordPrompt
    
    controller.autoInputAction = true
    return controller
}

public func InputPasswordController(context: any AccountContextProtocol, title: String, desc: String, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>) -> InputDataModalController {
    var dismiss: (() -> Void)?
    let controller = makeInputPasswordForm(context: context, title: title, desc: desc, checker: checker, completed: {
        dismiss?()
    })
    let interactions = ModalInteractions(acceptTitle: strings().navigationDone, accept: { [weak controller] in
        
        controller?.validateInputValues()
        
    }, singleButton: true)
    
    
    let modalController = InputDataModalController(controller, modalInteractions: interactions, size: NSMakeSize(300, 300))
    
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modalController] in
        modalController?.close()
    })
    
    dismiss = { [weak modalController] in
        modalController?.close()
    }
    
    return modalController
}

public func pushInputPasswordController(in modal: InputDataModalController, context: any AccountContextProtocol, title: String, desc: String, checker: @escaping (String) -> Signal<Never, InputPasswordValueError>) {
    var dismiss: (() -> Void)?
    let controller = makeInputPasswordForm(context: context, title: title, desc: desc, checker: checker, completed: {
        dismiss?()
    })
    dismiss = { [weak modal, weak controller] in
        guard let modal, modal.current === controller else { return }
        modal.close()
    }
    controller.analyticsContext = modal.analyticsContext
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
        modal?.pop(animated: true)
    }, isCloseButton: false)
    controller._frameRect = modal.frame.size.bounds
    modal.push(controller, animated: true)
    let done = strings().navigationDone
    modal.modalInteractions?.acceptTitle = done
    modal.modalInteractions?.updateDone { $0.set(text: done, for: .Normal) }
}
