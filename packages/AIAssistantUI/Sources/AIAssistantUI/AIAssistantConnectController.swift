import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import GeneralRows
import LocalAgent

private let _id_header = InputDataIdentifier("_id_header")
private let _id_key = InputDataIdentifier("_id_key")
private func _id_provider(_ id: String) -> InputDataIdentifier {
    return InputDataIdentifier("_id_provider_\(id)")
}

struct AIAssistantCredentialsState: Equatable {
    var providers: [LocalAgentProvider] = AIAssistantService.fallbackProviders
    var provider: String = AIAssistantService.fallbackProviders[0].id
    var error: String?
    var busy = false
    var savedProvider: String?

    var canReuseKey: Bool {
        return savedProvider == provider || selected?.isLocal == true || selected?.isSignIn == true
    }

    var selected: LocalAgentProvider? {
        return providers.first(where: { $0.id == provider })
    }
}

func credentialsEntries(_ state: AIAssistantCredentialsState, sectionId: inout Int32, index: inout Int32, select: @escaping (String) -> Void, openLink: @escaping (String) -> Void, keyPlaceholder: String) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantConnectControllerModelProvider), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    for (i, provider) in state.providers.enumerated() {
        let viewType = bestGeneralViewType(state.providers, for: i)
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_provider(provider.id), data: .init(name: provider.title, color: theme.colors.text, type: .selectable(provider.id == state.provider), viewType: viewType, enabled: !state.busy, action: {
            select(provider.id)
        })))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    if let provider = state.selected, provider.isLocal {
        let link = provider.keyPage.isEmpty ? "" : strings().aiAssistantConnectControllerDownloadIt(provider.keyPage)
        entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(strings().aiAssistantConnectControllerLocalProviderInfo(provider.title, link), linkHandler: openLink), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        if let error = state.error {
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(error), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
            index += 1
        }
        return entries
    }

    if let provider = state.selected, provider.isSignIn {
        entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(strings().aiAssistantConnectControllerChatGPTPlanInfo(provider.keyPage), linkHandler: openLink), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        if let error = state.error {
            entries.append(.desc(sectionId: sectionId, index: index, text: .plain(error), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
            index += 1
        }
        return entries
    }

    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantConnectControllerAPIKey), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
    index += 1
    entries.append(.input(sectionId: sectionId, index: index, value: .string(nil), error: state.error.map { InputDataValueError(description: $0, target: .data) }, identifier: _id_key, mode: .secure, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: keyPlaceholder, filter: { $0.trimmingCharacters(in: .whitespacesAndNewlines) }, limit: 400))
    index += 1

    if let provider = state.selected {
        let link = provider.keyPage.isEmpty ? "" : strings().aiAssistantConnectControllerGetAKey(provider.title, provider.keyPage)
        entries.append(.desc(sectionId: sectionId, index: index, text: .markdown(strings().aiAssistantConnectControllerKeyStorageInfo(provider.title, link), linkHandler: openLink), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
    }
    return entries
}

private struct ConnectState: Equatable {
    var error: String?
}

private func entries(_ state: ConnectState) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: nil, comparable: nil, item: { initialSize, stableId in
        return AIAssistantHeaderRowItem(initialSize, stableId: stableId, title: strings().aiAssistantConnectControllerConnectAIAssistant, text: strings().aiAssistantConnectControllerConnectionInfo, demo: [], options: [
            ("bubble.left.and.text.bubble.right", strings().aiAssistantConnectControllerReadsChatsYouAllow, strings().aiAssistantConnectControllerAllowedChatsInfo),
            ("checkmark.shield", strings().aiAssistantConnectControllerAsksBeforeActing, strings().aiAssistantConnectControllerConfirmationInfo),
            ("macwindow", strings().aiAssistantConnectControllerWorksWithYourMac, strings().aiAssistantConnectControllerMacPermissionsInfo),
            ("waveform", strings().aiAssistantConnectControllerUnderstandsVoice, strings().aiAssistantConnectControllerVoicePluginInfo),
        ])
    }))
    index += 1

    if let error = state.error {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(error), data: .init(color: theme.colors.redUI, viewType: .textBottomItem)))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    return entries
}

public func AIAssistantConnectController(context: any AccountContextProtocol, connected: @escaping () -> Void) -> InputDataModalController {
    let actionsDisposable = DisposableSet()
    let initialState = ConnectState()
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((ConnectState) -> ConnectState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let service = AIAssistantService.shared
    var close: (() -> Void)?
    var accepted = false
    var busy = false

    actionsDisposable.add((service.connection |> deliverOnMainQueue).start(next: { connection in
        if let status = connection.status, status.paired, !accepted {
            accepted = true
            close?()
            connected()
        }
    }))

    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantConnectControllerAIAssistant)
    AIAssistantProtectedScreens.protect(controller)

    controller.validateData = { _ in
        guard !busy else {
            return .none
        }
        busy = true
        updateState { current in
            var current = current
            current.error = nil
            return current
        }
        return .fail(.doSomething(next: { _ in
            actionsDisposable.add(showModalProgress(signal: service.pair() |> deliverOnMainQueue, for: context.window).start(next: { _ in
                guard !accepted else {
                    return
                }
                accepted = true
                close?()
                connected()
            }, error: { error in
                busy = false
                updateState { current in
                    var current = current
                    current.error = AIAssistantChatContents.describe(error)
                    return current
                }
            }))
        }))
    }

    controller.onDeinit = {
        if !accepted {
            _ = service.declinePairing().start()
        }
        actionsDisposable.dispose()
    }

    controller.returnKeyInvocation = { _, _ in
        return .nothing
    }

    let modalInteractions = ModalInteractions(acceptTitle: strings().aiAssistantConnectControllerConnect, accept: { [weak controller] in
        controller?.validateInputValues()
    }, singleButton: true)

    let modalController = InputDataModalController(controller, modalInteractions: modalInteractions, size: NSMakeSize(380, 0))

    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: {
        close?()
    })

    close = { [weak modalController] in
        modalController?.modal?.close()
    }

    return modalController
}
