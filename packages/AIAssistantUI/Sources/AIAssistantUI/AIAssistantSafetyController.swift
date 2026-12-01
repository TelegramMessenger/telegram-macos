import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import InputDataUI
import GeneralRows
import AlertsUI
import LocalAgent

private let _id_general = InputDataIdentifier("_id_general")
private func _id_agent(_ id: Int) -> InputDataIdentifier {
    return InputDataIdentifier("_id_agent_\(id)")
}
private func _id_level(_ level: AIAgentAccess.Level) -> InputDataIdentifier {
    return InputDataIdentifier("_id_level_\(level.rawValue)")
}
private let _id_all_chats = InputDataIdentifier("_id_all_chats")
private func _id_folder(_ id: Int32) -> InputDataIdentifier {
    return InputDataIdentifier("_id_folder_\(id)")
}

extension AIAgentAccess.Level {
    var title: String {
        switch self {
        case .full:
            return strings().aiAssistantSafetyControllerCanAct
        case .ask:
            return strings().aiAssistantSafetyControllerAskBeforeEveryChange
        case .readOnly:
            return strings().aiAssistantSafetyControllerReadOnly
        }
    }

    var summary: String {
        switch self {
        case .full:
            return strings().aiAssistantSafetyControllerFollowsYourTelegramPermissions
        case .ask:
            return strings().aiAssistantSafetyControllerAskBeforeChangesInfo
        case .readOnly:
            return strings().aiAssistantSafetyControllerReadOnlyInfo
        }
    }
}

func accessSummary(_ access: AIAgentAccess) -> String {
    let scope = access.folders.isEmpty ? strings().aiAssistantSafetyControllerAllChats : strings().aiAssistantSafetyControllerFoldersOther(access.folders.count)
    return access.level == .full ? scope : "\(access.level.title) · \(scope)"
}

func AIAgentAccessListController(context: any AccountContextProtocol) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let agentsPromise = ValuePromise<[LocalAgentCustomAgent]>([], ignoreRepeated: true)
    let versionPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    var version = 0
    var getController: (() -> InputDataController?)?

    actionsDisposable.add((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents in
        agentsPromise.set(agents)
    }))

    let open: (String, String) -> Void = { key, name in
        let controller = AIAgentAccessController(context: context, key: key, name: name, changed: {
            version += 1
            versionPromise.set(version)
        })
        getController?()?.navigationController?.push(controller)
    }

    let signal = combineLatest(queue: prepareQueue, agentsPromise.get(), versionPromise.get()) |> map { agents, _ -> InputDataSignalValue in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSafetyControllerAgents), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1

        let rows: [(InputDataIdentifier, String, String)] = [(_id_general, AIAgentAccess.key(agent: nil), strings().aiAssistantSafetyControllerGeneralAssistant)] + agents.map { (_id_agent($0.id), AIAgentAccess.key(agent: $0.id), $0.name) }
        for (i, row) in rows.enumerated() {
            let access = AIAgentAccessStore.shared.access(for: row.1)
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: row.0, data: .init(name: row.2, color: theme.colors.text, type: .nextContext(accessSummary(access)), viewType: bestGeneralViewType(rows, for: i), action: {
                open(row.1, row.2)
            })))
            index += 1
        }
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSafetyControllerAgentAccessInfo), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        return InputDataSignalValue(entries: entries)
    }

    let controller = InputDataController(dataSignal: signal, title: strings().aiAssistantSafetyControllerAgentAccess, removeAfterDisappear: false)
    AIAssistantProtectedScreens.protect(controller)
    getController = { [weak controller] in
        return controller
    }
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    return controller
}

func AIAgentAccessController(context: any AccountContextProtocol, key: String, name: String, changed: @escaping () -> Void) -> InputDataController {
    let actionsDisposable = DisposableSet()
    let initial = AIAgentAccessStore.shared.access(for: key)
    let accessValue = Atomic(value: initial)
    let accessPromise = ValuePromise(initial, ignoreRepeated: true)
    let foldersPromise = ValuePromise<[LocalAgentFolder]>([], ignoreRepeated: true)

    let update: ((inout AIAgentAccess) -> Void) -> Void = { f in
        let value = accessValue.modify { current in
            var current = current
            f(&current)
            return current
        }
        AIAgentAccessStore.shared.set(value, for: key)
        accessPromise.set(value)
        changed()
    }

    actionsDisposable.add((context.engine.peers.currentChatListFilters() |> deliverOnMainQueue).start(next: { filters in
        foldersPromise.set(filters.compactMap(LocalAgentFolder.init))
    }))

    let signal = combineLatest(queue: prepareQueue, accessPromise.get(), foldersPromise.get()) |> map { access, folders -> InputDataSignalValue in
        var entries: [InputDataEntry] = []
        var sectionId: Int32 = 0
        var index: Int32 = 0

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSafetyControllerCanChangeThings), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let levels = AIAgentAccess.Level.allCases
        for (i, level) in levels.enumerated() {
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_level(level), data: .init(name: level.title, color: theme.colors.text, type: .selectable(access.level == level), viewType: bestGeneralViewType(levels, for: i), action: {
                update { $0.level = level }
            })))
            index += 1
        }
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(access.level.summary), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(strings().aiAssistantSafetyControllerCanSee), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1
        let available = Set(folders.map(\.id))
        let selected = access.folders.filter { available.contains($0) }
        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_all_chats, data: .init(name: strings().aiAssistantSafetyControllerAllChats, color: theme.colors.text, type: .selectable(access.folders.isEmpty), viewType: folders.isEmpty ? .singleItem : .firstItem, action: {
            update { $0.folders = [] }
        })))
        index += 1
        for (i, folder) in folders.enumerated() {
            let isOn = selected.contains(folder.id)
            let title = [folder.emoji, folder.title].compactMap { $0 }.joined(separator: " ")
            entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: _id_folder(folder.id), data: .init(name: title, color: theme.colors.text, type: .selectable(isOn), viewType: i == folders.count - 1 ? .lastItem : .innerItem, action: {
                update { access in
                    if isOn {
                        access.folders.removeAll { $0 == folder.id }
                    } else {
                        access.folders = access.folders.filter { available.contains($0) } + [folder.id]
                    }
                }
            })))
            index += 1
        }
        let scopeText = folders.isEmpty ? strings().aiAssistantSafetyControllerCreateFoldersInfo : strings().aiAssistantSafetyControllerSelectFoldersInfo
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(scopeText), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1

        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        return InputDataSignalValue(entries: entries)
    }

    let controller = InputDataController(dataSignal: signal, title: name)
    AIAssistantProtectedScreens.protect(controller)
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    return controller
}
