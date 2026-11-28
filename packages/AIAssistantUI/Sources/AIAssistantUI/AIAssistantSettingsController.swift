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
import AlertsUI
import LocalAgent

private let _id_header = InputDataIdentifier("_id_header")
private let _id_status = InputDataIdentifier("_id_status")
private let _id_model = InputDataIdentifier("_id_model")
private let _id_voice = InputDataIdentifier("_id_voice")
private let _id_app_version = InputDataIdentifier("_id_app_version")
private let _id_open_chat = InputDataIdentifier("_id_open_chat")
private let _id_open_harness = InputDataIdentifier("_id_open_harness")
private let _id_save = InputDataIdentifier("_id_save")
private let _id_clear = InputDataIdentifier("_id_clear")
private let _id_disconnect = InputDataIdentifier("_id_disconnect")
private let _id_key = InputDataIdentifier("_id_key")
private let _id_access = InputDataIdentifier("_id_access")
private let _id_deep_memory = InputDataIdentifier("_id_deep_memory")
private let _id_learn_usage = InputDataIdentifier("_id_learn_usage")
private let _id_finish_sound = InputDataIdentifier("_id_finish_sound")
private let _id_lock_with_mac = InputDataIdentifier("_id_lock_with_mac")

private final class Arguments {
    let openChat: () -> Void
    let openHarness: (Bool) -> Void
    let select: (String) -> Void
    let openLink: (String) -> Void
    let save: () -> Void
    let clear: () -> Void
    let disconnect: () -> Void
    let openAccess: () -> Void
    let toggleDeepMemory: (Bool) -> Void
    let toggleLearnUsage: (Bool) -> Void
    let toggleFinishSound: (Bool) -> Void
    let toggleLockWithMac: (Bool) -> Void
    init(openChat: @escaping () -> Void, openHarness: @escaping (Bool) -> Void, select: @escaping (String) -> Void, openLink: @escaping (String) -> Void, save: @escaping () -> Void, clear: @escaping () -> Void, disconnect: @escaping () -> Void, openAccess: @escaping () -> Void, toggleDeepMemory: @escaping (Bool) -> Void, toggleLearnUsage: @escaping (Bool) -> Void, toggleFinishSound: @escaping (Bool) -> Void, toggleLockWithMac: @escaping (Bool) -> Void) {
        self.toggleFinishSound = toggleFinishSound
        self.toggleLockWithMac = toggleLockWithMac
        self.toggleDeepMemory = toggleDeepMemory
        self.toggleLearnUsage = toggleLearnUsage
        self.openAccess = openAccess
        self.openChat = openChat
        self.openHarness = openHarness
        self.select = select
        self.openLink = openLink
        self.save = save
        self.clear = clear
        self.disconnect = disconnect
    }
}

private struct State: Equatable {
    var connection: AIAssistantConnection = .notRunning
    var credentials = AIAssistantCredentialsState()
    var providerEdited = false
    var enabled = false
    var learnUsageOverride: Bool?
    var deepMemoryOverride: Bool?
    var finishSound = AIAssistantFinishSound.isEnabled
    var lockWithMac = LocalAgentLockPolicy.locksWithScreen

    var learnUsage: Bool {
        return learnUsageOverride ?? connection.status?.learnUsage ?? false
    }

    var deepMemory: Bool? {
        guard let value = connection.status?.deepMemory else {
            return nil
        }
        return deepMemoryOverride ?? value
    }
}

private func headerText(_ state: State) -> String {
    switch state.connection {
    case .notRunning:
        return strings().aiAssistantSettingsControllerOpenDictatorInfo
    case .unreachable:
        return strings().aiAssistantSettingsControllerDictatorUnavailable
    case let .connected(status):
        if !status.paired {
            return strings().aiAssistantSettingsControllerConnectDictatorInfo
        }
        if state.connection.isOnline {
            return strings().aiAssistantSettingsControllerAssistantRunning
        }
        return status.detail.isEmpty ? strings().aiAssistantSettingsControllerAssistantStarting : status.detail
    }
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let text = headerText(state)
    entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_header, equatable: InputDataEquatable(text), comparable: nil, item: { initialSize, stableId in
        return AIAssistantHeaderRowItem(initialSize, stableId: stableId, title: strings().aiAssistantSettingsControllerAIAssistant, text: text, demo: [], options: [])
    }))
    index += 1

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    let status = state.connection.status
    let paired = status?.paired ?? false

    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_status, data: .init(name: strings().aiAssistantSettingsControllerStatus, color: theme.colors.text, type: .context(state.connection.statusText.capitalizingFirstLetter()), viewType: paired ? .firstItem : .singleItem)))
    index += 1
    if let status, paired {
        let model = status.model.isEmpty ? status.providerTitle : "\(status.providerTitle) · \(status.model)"
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_model, data: .init(name: strings().aiAssistantSettingsControllerModel, color: theme.colors.text, type: .context(model), viewType: .innerItem)))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_voice, data: .init(name: strings().aiAssistantSettingsControllerVoiceMessages, color: theme.colors.text, type: .context(status.voice ? strings().aiAssistantSettingsControllerOn : strings().aiAssistantSettingsControllerNeedsWhisper), viewType: status.appUpdate == nil ? .lastItem : .innerItem)))
        index += 1
        if let update = status.appUpdate {
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_app_version, data: .init(name: strings().aiAssistantSettingsControllerDictator, color: theme.colors.text, type: .context(update.detail), viewType: .lastItem, action: update.hasUpdate ? { arguments.openHarness(false) } : nil)))
            index += 1
        }
    }
    if !status.map({ $0.voice }).orFalse, paired {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerInstallWhisperInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    if state.enabled || paired {
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_open_chat, data: .init(name: strings().aiAssistantSettingsControllerOpenChat, color: theme.colors.accent, type: .none, viewType: .firstItem, action: arguments.openChat)))
        index += 1
    }
    let canConnect = !paired && state.connection != .notRunning
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_open_harness, data: .init(name: canConnect ? strings().aiAssistantSettingsControllerConnectDictator : strings().aiAssistantSettingsControllerOpenDictator, color: theme.colors.accent, type: .none, viewType: state.enabled || paired ? .lastItem : .singleItem, action: {
        arguments.openHarness(canConnect)
    })))
    index += 1

    if state.enabled || paired {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerSafety), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_access, data: .init(name: strings().aiAssistantSettingsControllerAgentAccess, color: theme.colors.text, type: .next, viewType: .singleItem, action: arguments.openAccess)))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerAgentAccessInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        let lockWithMac = state.lockWithMac
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_lock_with_mac, data: .init(name: strings().aiAssistantSettingsControllerLockWithMac, color: theme.colors.text, type: .switchable(lockWithMac), viewType: .singleItem, action: {
            arguments.toggleLockWithMac(!lockWithMac)
        })))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerLockWithMacInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
    }

    if paired {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerMemory), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let deepMemory = state.deepMemory
        if let deepMemory {
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_deep_memory, data: .init(name: strings().aiAssistantSettingsControllerDeepMemory, color: theme.colors.text, type: .switchable(deepMemory), viewType: .firstItem, action: {
                arguments.toggleDeepMemory(!deepMemory)
            })))
            index += 1
        }
        let learnUsage = state.learnUsage
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_learn_usage, data: .init(name: strings().aiAssistantSettingsControllerLearnFromHowIUseTelegram, color: theme.colors.text, type: .switchable(learnUsage), viewType: deepMemory == nil ? .singleItem : .lastItem, action: {
            arguments.toggleLearnUsage(!learnUsage)
        })))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerUsageMemoryInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        let finishSound = state.finishSound
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_finish_sound, data: .init(name: strings().aiAssistantSettingsControllerSoundWhenATaskFinishes, color: theme.colors.text, type: .switchable(finishSound), viewType: .singleItem, action: {
            arguments.toggleFinishSound(!finishSound)
        })))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerFinishSoundInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(contentsOf: credentialsEntries(state.credentials, sectionId: &sectionId, index: &index, select: arguments.select, openLink: arguments.openLink, keyPlaceholder: status?.provider == state.credentials.provider ? strings().aiAssistantSettingsControllerLeaveEmptyToKeepTheCurrentKey : strings().aiAssistantSettingsControllerPasteAPIKey))

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_save, data: .init(name: strings().aiAssistantSettingsControllerSaveAndRestartAssistant, color: theme.colors.accent, type: state.credentials.busy ? .loading : .none, viewType: .singleItem, enabled: !state.credentials.busy, action: arguments.save)))
        index += 1
    }

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1

    if state.enabled || paired {
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_clear, data: .init(name: strings().aiAssistantSettingsControllerClearChatHistory, color: theme.colors.text, type: .none, viewType: .firstItem, action: arguments.clear)))
        index += 1
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_disconnect, data: .init(name: strings().aiAssistantSettingsControllerDisconnect, color: theme.colors.redUI, type: .none, viewType: .lastItem, action: arguments.disconnect)))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSettingsControllerDisconnectInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    }

    return entries
}

public func AIAssistantSettingsController(context: any AccountContextProtocol, initialProvider: String? = nil, openChat: @escaping () -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let service = AIAssistantService.shared
    var initialState = State(connection: service.currentConnection, enabled: service.isEnabled)
    if let initialProvider {
        initialState.credentials.provider = initialProvider
        initialState.providerEdited = true
    }
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    var getController: (() -> InputDataController?)?

    actionsDisposable.add(combineLatest(queue: .mainQueue(), service.connection, service.enabled).start(next: { connection, enabled in
        updateState { current in
            var current = current
            current.connection = connection
            current.enabled = enabled
            if let status = connection.status {
                if current.learnUsageOverride == status.learnUsage {
                    current.learnUsageOverride = nil
                }
                if current.deepMemoryOverride == status.deepMemory {
                    current.deepMemoryOverride = nil
                }
            }
            if !current.providerEdited, let status = connection.status, !status.provider.isEmpty {
                current.credentials.provider = status.provider
            }
            return current
        }
    }))
    if initialProvider == nil, let provider = service.currentConnection.status?.provider, !provider.isEmpty {
        updateState { current in
            var current = current
            current.credentials.provider = provider
            return current
        }
    }
    actionsDisposable.add((service.providers() |> deliverOnMainQueue).start(next: { providers in
        guard !providers.isEmpty else {
            return
        }
        updateState { current in
            var current = current
            current.credentials.providers = providers
            return current
        }
    }))

    let updateMemory: (Bool?, Bool?) -> Void = { learnUsage, deep in
        updateState { current in
            var current = current
            if let learnUsage {
                current.learnUsageOverride = learnUsage
            }
            if let deep {
                current.deepMemoryOverride = deep
            }
            return current
        }
        actionsDisposable.add((service.setMemorySettings(learnUsage: learnUsage, deep: deep) |> deliverOnMainQueue).start(next: { result in
            updateState { current in
                var current = current
                if learnUsage != nil {
                    current.learnUsageOverride = current.connection.status?.learnUsage == result.learnUsage ? nil : result.learnUsage
                }
                if deep != nil {
                    current.deepMemoryOverride = current.connection.status?.deepMemory == result.deep ? nil : result.deep
                }
                return current
            }
        }, error: { error in
            updateState { current in
                var current = current
                current.learnUsageOverride = nil
                current.deepMemoryOverride = nil
                return current
            }
            showModalText(for: context.window, text: AIAssistantChatContents.describe(error))
        }))
    }

    let saveCredentials: (String, Bool, @escaping (Bool) -> Void) -> Void = { key, notify, completion in
        let state = stateValue.with { $0 }
        guard !state.credentials.busy else {
            completion(false)
            return
        }
        updateState { current in
            var current = current
            current.credentials.busy = true
            current.credentials.error = nil
            return current
        }
        actionsDisposable.add((service.updateCredentials(provider: state.credentials.provider, apiKey: key) |> deliverOnMainQueue).start(error: { error in
            updateState { current in
                var current = current
                current.credentials.busy = false
                current.credentials.error = AIAssistantChatContents.describe(error)
                return current
            }
            completion(false)
        }, completed: {
            updateState { current in
                var current = current
                current.credentials.busy = false
                current.providerEdited = false
                current.credentials.provider = state.credentials.provider
                return current
            }
            if notify {
                showModalText(for: context.window, text: state.credentials.selected?.isSignIn == true ? strings().aiAssistantSettingsControllerRestartingWithChatGPT : strings().aiAssistantSettingsControllerRestartingWithKey)
            }
            completion(true)
        }))
    }

    let arguments = Arguments(openChat: openChat, openHarness: { connect in
        AIAssistantService.openHarness(connect: connect)
    }, select: { id in
        updateState { current in
            var current = current
            current.credentials.provider = id
            current.providerEdited = true
            current.credentials.error = nil
            return current
        }
    }, openLink: { link in
        guard let url = URL(string: link) else { return }
        confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: "Open Link?", information: link, action: "Open Link", blockedInformation: "Links are blocked by your Lockdown Mode settings.") { confirmed in //TODOLANG
            if confirmed { NSWorkspace.shared.open(url) }
        }
    }, save: {
        let key = getController?()?.fetchData()[_id_key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        saveCredentials(key, true, { _ in })
    }, clear: {
        verifyAlert(for: context.window, header: strings().aiAssistantSettingsControllerClearChatHistory, information: strings().aiAssistantSettingsControllerClearHistoryConfirmation, ok: strings().aiAssistantSettingsControllerClear, successHandler: { _ in
            AIAssistantChatContents.shared(context: context).clearHistory()
        })
    }, disconnect: {
        verifyAlert(for: context.window, header: strings().aiAssistantSettingsControllerDisconnectAIAssistant, information: strings().aiAssistantSettingsControllerDisconnectConfirmation, ok: strings().aiAssistantSettingsControllerDisconnect, successHandler: { _ in
            actionsDisposable.add(service.disconnect().start())
        })
    }, openAccess: {
        getController?()?.navigationController?.push(AIAgentAccessListController(context: context))
    }, toggleDeepMemory: { value in
        updateMemory(nil, value)
    }, toggleLearnUsage: { value in
        updateMemory(value, nil)
    }, toggleFinishSound: { value in
        AIAssistantFinishSound.isEnabled = value
        updateState { current in
            var current = current
            current.finishSound = value
            return current
        }
        if value {
            AIAssistantFinishSound.play()
        }
    }, toggleLockWithMac: { value in
        LocalAgentLockPolicy.locksWithScreen = value
        updateState { current in
            var current = current
            current.lockWithMac = value
            return current
        }
    })
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantSettingsControllerAIAssistant, removeAfterDisappear: false)
    AIAssistantProtectedScreens.protect(controller)

    getController = { [weak controller] in
        return controller
    }

    controller.validateData = { data in
        let state = stateValue.with { $0 }
        guard !state.credentials.busy else {
            return .none
        }
        let key = data[_id_key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let status = state.connection.status, status.paired else {
            return .success(.navigationBack)
        }
        if key.isEmpty, !state.providerEdited, status.provider == state.credentials.provider, status.hasKey || state.credentials.selected?.isLocal == true || state.credentials.selected?.isSignIn == true {
            return .success(.navigationBack)
        }
        return .fail(.doSomething(next: { finish in
            saveCredentials(key, false) { saved in
                finish(saved ? .success(.navigationBack) : .none)
            }
        }))
    }

    controller.onDeinit = {
        actionsDisposable.dispose()
    }

    return controller
}

extension AIAssistantService {
    public static func openHarness(section: String?) {
        if let section, NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://open/\(section)") {
            NSWorkspace.shared.open(url)
        } else {
            openHarness()
        }
    }

    public static func openHarness(connect: Bool = false) {
        if connect, NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) != nil, let url = URL(string: "agent-harness://connect") {
            NSWorkspace.shared.open(url)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: harnessBundleIdentifier) {
            NSWorkspace.shared.open(url)
        } else {
            showModalText(for: mainWindow, text: strings().aiAssistantSettingsControllerDictatorNotInstalled)
        }
    }
}

private extension Optional where Wrapped == Bool {
    var orFalse: Bool {
        return self ?? false
    }
}

private extension String {
    func capitalizingFirstLetter() -> String {
        return prefix(1).uppercased() + dropFirst()
    }
}
