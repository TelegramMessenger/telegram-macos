import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext
import InputDataUI
import LocalAgent
import LoomCore

public enum AIAgentAccessLoom {
    private static let changed = Notification.Name("AIAgentAccessLoomChanged")

    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("aiAccess.list") { _, _, update in
            var agents: [LocalAgentCustomAgent] = []
            let publish = { update(listValue(agents)) }
            publish()
            let observer = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in publish() }
            let disposable = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { value in
                agents = value
                publish()
            })
            return {
                disposable.dispose()
                NotificationCenter.default.removeObserver(observer)
            }
        }
        libraries.implementSource("aiAccess.get") { args, _, update in
            let key = args.first?.text ?? ""
            let publish = {
                let access = AIAgentAccessStore.shared.access(for: key)
                update(.record(["level": .string(access.level.rawValue), "allChats": .bool(access.folders.isEmpty)]))
            }
            publish()
            let observer = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in publish() }
            return { NotificationCenter.default.removeObserver(observer) }
        }
        libraries.implementSource("aiAccess.folders") { args, call, update in
            guard let context = account(call) else { return {} }
            let key = args.first?.text ?? ""
            var folders: [LocalAgentFolder] = []
            let publish = {
                let selected = Set(AIAgentAccessStore.shared.access(for: key).folders)
                update(.list(folders.map { folder in
                    .record(["id": .string("folder.\(folder.id)"), "folderId": .int(Int(folder.id)), "title": .string([folder.emoji, folder.title].compactMap { $0 }.joined(separator: " ")), "on": .bool(selected.contains(folder.id))])
                }))
            }
            let observer = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in publish() }
            let disposable = (context.engine.peers.currentChatListFilters() |> deliverOnMainQueue).start(next: { filters in
                folders = filters.compactMap(LocalAgentFolder.init)
                publish()
            })
            return {
                disposable.dispose()
                NotificationCenter.default.removeObserver(observer)
            }
        }
        libraries.implementAction("aiAccess.setLevel") { args, _ in
            guard args.count == 2, let level = AIAgentAccess.Level(rawValue: args[1].text) else { return }
            change(args[0].text) { $0.level = level }
        }
        libraries.implementAction("aiAccess.setFolders") { args, _ in
            guard args.count == 2 else { return }
            let ids: [Int32] = (args[1].asList ?? []).compactMap { value in
                guard case let .record(fields) = value, case let .int(id)? = fields["folderId"] else { return nil }
                return Int32(id)
            }
            change(args[0].text) { $0.folders = ids }
        }
        libraries.implementAction("aiAccess.open") { args, call in
            guard args.count == 2, let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), let context = screen.account as? any AccountContextProtocol,
                  let controller = LoomScreens.controller("ai.access.agent", context: context, state: ["key": .string(args[0].text)]) as? LoomScreenController else { return }
            controller.titleText = args[1].text
            controller.doneTitleKey = "Navigation.Done"
            AIAssistantProtectedScreens.protect(controller)
            screen.navigationController?.push(controller)
        }
    }

    private static func account(_ call: LoomCall) -> (any AccountContextProtocol)? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0)?.account as? any AccountContextProtocol }
    }

    private static func change(_ key: String, _ f: (inout AIAgentAccess) -> Void) {
        var access = AIAgentAccessStore.shared.access(for: key)
        f(&access)
        AIAgentAccessStore.shared.set(access, for: key)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static func record(id: String, key: String, name: String) -> Value {
        let access = AIAgentAccessStore.shared.access(for: key)
        return .record(["id": .string(id), "key": .string(key), "name": .string(name), "level": .string(access.level.rawValue), "folders": .int(access.folders.count)])
    }

    private static func listValue(_ agents: [LocalAgentCustomAgent]) -> Value {
        .record([
            "general": record(id: "general", key: AIAgentAccess.key(agent: nil), name: ""),
            "agents": .list(agents.map { record(id: "agent.\($0.id)", key: AIAgentAccess.key(agent: $0.id), name: $0.name) }),
        ])
    }
}
