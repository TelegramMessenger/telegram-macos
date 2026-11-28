import Cocoa
import TGUIKit
import SwiftSignalKit
import GeneralRows
import InputDataUI
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils

private let agentKeyId = InputDataIdentifier("agent_api_key")
private let agentConnectId = InputDataIdentifier("agent_connect")

private struct AgentKeyState: Equatable {
    var key = ""
    var connecting = false
    var error: String?
}

private func agentKeyEntries(_ state: AgentKeyState, context: any AccountContextProtocol, provider: AgentProvider, connect: @escaping () -> Void) -> [InputDataEntry] {
    var entries: [InputDataEntry] = [.sectionId(0, type: .normal)]
    entries.append(.custom(sectionId: 1, index: 0, value: .none, identifier: .init("agent_provider"), equatable: .init(provider), comparable: nil, item: { size, stableId in
        AgentProviderRowItem(size, stableId: stableId, context: context, provider: provider, viewType: .singleItem)
    }))
    entries.append(.sectionId(1, type: .normal))
    entries.append(.desc(sectionId: 2, index: 1, text: .plain(strings().agentProviderControllerAPIKeyHeader), data: .init(viewType: .textTopItem)))
    let keyIssuer = provider.vendor.isEmpty ? provider.name : provider.vendor
    entries.append(.input(sectionId: 2, index: 2, value: .string(state.key), error: state.error.map { .init(description: $0, target: .data) }, identifier: agentKeyId, mode: .secure, data: .init(viewType: .singleItem), placeholder: nil, inputPlaceholder: strings().agentProviderControllerPasteAPIKey(keyIssuer), filter: { $0 }, limit: 4096))
    if let keyUrl = provider.keyUrl {
        entries.append(.desc(sectionId: 2, index: 3, text: .markdown(strings().agentProviderControllerGetAPIKey(keyIssuer, keyUrl), linkHandler: { link in
            LinkHooks.shared.openExternalLink(link, false)
        }), data: .init(viewType: .textBottomItem)))
    } else {
        entries.append(.desc(sectionId: 2, index: 3, text: .plain(strings().agentProviderControllerGetAPIKeySettings), data: .init(viewType: .textBottomItem)))
    }
    entries.append(.sectionId(2, type: .normal))
    entries.append(.custom(sectionId: 3, index: 4, value: .none, identifier: agentConnectId, equatable: .init(state), comparable: nil, item: { size, stableId in
        AgentConnectRowItem(size, stableId: stableId, title: state.connecting ? strings().agentProviderControllerConnecting : strings().agentProviderControllerConnect(provider.name), connecting: state.connecting, enabled: !state.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: connect)
    }))
    entries.append(.sectionId(3, type: .normal))
    return entries
}

private func agentKeyController(context: any AccountContextProtocol, service: any AgentService, provider: AgentProvider, connected: @escaping (AgentConnection) -> Void) -> InputDataController {
    let operation = MetaDisposable()
    let initialState = AgentKeyState()
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((AgentKeyState) -> AgentKeyState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let connect: () -> Void = {
        let state = stateValue.with { $0 }
        guard !state.connecting else { return }
        let key = state.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            updateState { current in
                var current = current
                current.error = strings().agentProviderControllerEnterAPIKey
                return current
            }
            return
        }
        updateState { current in
            var current = current
            current.connecting = true
            current.error = nil
            return current
        }
        operation.set((service.connect(provider: provider, apiKey: key) |> deliverOnMainQueue).start(next: { connection in
            updateState { _ in AgentKeyState() }
            connected(connection)
        }, error: { error in
            updateState { current in
                var current = current
                current.connecting = false
                switch error {
                case .invalidKey: current.error = strings().agentProviderControllerInvalidAPIKey
                case .unavailable: current.error = strings().agentProviderControllerProviderNoResponse(provider.name)
                case .missingKey, .invalidProvider, .invalidModel, .invalidEffort, .generic: current.error = strings().agentProviderControllerConnectFailed
                }
                return current
            }
        }))
    }
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        InputDataSignalValue(entries: agentKeyEntries(state, context: context, provider: provider, connect: connect))
    }
    let controller = InputDataController(dataSignal: signal, title: strings().agentProviderControllerAPIKey, hasDone: false)
    controller.validateData = { _ in
        connect()
        return .fail(.none)
    }
    controller.updateDatas = { data in
        if let key = data[agentKeyId]?.stringValue {
            updateState { current in
                var current = current
                guard !current.connecting else { return current }
                if current.key != key {
                    current.key = key
                    current.error = nil
                }
                return current
            }
        }
        return .fail(.none)
    }
    controller.afterDisappear = {
        operation.set(nil)
        updateState { _ in AgentKeyState() }
    }
    controller.willDisappear = { controller in controller.afterDisappear() }
    controller.onDeinit = { operation.dispose() }
    return controller
}

func AgentProviderController(context: any AccountContextProtocol, service: any AgentService, botName: String, start: @escaping () -> Void) -> InputDataModalController {
    var chooseProvider: ((AgentProvider) -> Void)?
    var reloadProviders: (() -> Void)?
    let providersPromise = ValuePromise<[AgentProvider]??>(nil, ignoreRepeated: true)
    let providersDisposable = MetaDisposable()
    let loadProviders: () -> Void = {
        providersPromise.set(nil)
        providersDisposable.set((service.providers() |> deliverOnMainQueue).start(next: { providers in
            providersPromise.set(.some(providers))
        }, error: { _ in
            providersPromise.set(.some(nil))
        }))
    }
    reloadProviders = loadProviders
    let signal = providersPromise.get() |> deliverOnPrepareQueue |> map { providers -> InputDataSignalValue in
        var entries: [InputDataEntry] = [.sectionId(0, type: .normal)]
        entries.append(.desc(sectionId: 1, index: 0, text: .plain(strings().agentProviderControllerProviderHeader), data: .init(viewType: .textTopItem)))
        switch providers {
        case .none:
            entries.append(.general(sectionId: 1, index: 1, value: .none, error: nil, identifier: .init("agent_providers_loading"), data: .init(name: strings().agentProviderControllerLoadingProviders, color: theme.colors.grayText, type: .loading, viewType: .singleItem, enabled: false)))
        case .some(.none):
            entries.append(.general(sectionId: 1, index: 1, value: .none, error: nil, identifier: .init("agent_providers_retry"), data: .init(name: strings().agentProviderControllerLoadFailed, color: theme.colors.accent, viewType: .singleItem, action: {
                reloadProviders?()
            })))
        case let .some(.some(list)):
            for (index, provider) in list.enumerated() {
                entries.append(.custom(sectionId: 1, index: Int32(index + 1), value: .none, identifier: .init("agent_provider_\(provider.id)"), equatable: .init(provider), comparable: nil, item: { size, stableId in
                    AgentProviderRowItem(size, stableId: stableId, context: context, provider: provider, type: .next, viewType: bestGeneralViewType(list, for: index), action: {
                        chooseProvider?(provider)
                    })
                }))
            }
        }
        entries.append(.desc(sectionId: 1, index: 1000, text: .plain(strings().agentProviderControllerSelectProvider), data: .init(viewType: .textBottomItem)))
        entries.append(.sectionId(1, type: .normal))
        return InputDataSignalValue(entries: entries)
    }
    let controller = InputDataController(dataSignal: signal, title: strings().agentProviderControllerConnectAPIKey, hasDone: false)
    let modalController = InputDataModalController(controller, size: NSMakeSize(380, 400))
    controller.onDeinit = {
        providersDisposable.dispose()
    }
    loadProviders()
    modalController.didPopController = { controller in controller.afterDisappear() }
    controller.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modalController] in
        modalController?.modal?.close()
    })
    chooseProvider = { [weak modalController] provider in
        guard let modalController else { return }
        let keyController = agentKeyController(context: context, service: service, provider: provider, connected: { [weak modalController] connection in
            modalController?.modal?.close()
            showModalText(for: context.window, text: strings().agentProviderControllerReady(botName), title: strings().agentProviderControllerConnected(connection.provider.name), button: strings().agentProviderControllerStart, callback: { _ in start() })
        })
        keyController._frameRect = modalController.frame.size.bounds
        keyController.bar = .init(height: 0)
        keyController.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modalController] in
            modalController?.pop(animated: true)
        }, isCloseButton: false)
        modalController.push(keyController, animated: true)
    }
    return modalController
}
