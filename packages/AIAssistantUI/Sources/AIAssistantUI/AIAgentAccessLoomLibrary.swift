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
            let publish = { update(.record(accessFields(for: key))) }
            publish()
            let observer = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in publish() }
            return { NotificationCenter.default.removeObserver(observer) }
        }
        libraries.implementSource("aiAccess.folders") { args, call, update in
            guard let context = account(call) else { return {} }
            let key = args.first?.text ?? ""
            var folders: [Value] = []
            let publish = {
                update(.record(["items": .list(folders), "selected": folderIds(for: AIAgentAccessStore.shared.access(for: key))]))
            }
            let observer = NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in publish() }
            let disposable = (context.engine.peers.currentChatListFilters() |> deliverOnMainQueue).start(next: { filters in
                folders = filters.map { filter in
                    switch filter {
                    case .allChats:
                        return .record(["id": .int(0), "title": .null, "emoticon": .null])
                    case let .filter(id, title, emoticon, _):
                        return .record(["id": .int(Int(id)), "title": .string(title.text), "emoticon": emoticon.map(Value.string) ?? .null])
                    }
                }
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

    private static func folderIds(for access: AIAgentAccess) -> Value {
        .list(access.folders.map { .int(Int($0)) })
    }

    private static func accessFields(for key: String) -> [String: Value] {
        let access = AIAgentAccessStore.shared.access(for: key)
        return ["level": .string(access.level.rawValue), "folders": folderIds(for: access)]
    }

    private static func listValue(_ agents: [LocalAgentCustomAgent]) -> Value {
        let generalKey = AIAgentAccess.key(agent: nil)
        var general = accessFields(for: generalKey)
        general["key"] = .string(generalKey)
        return .record([
            "general": .record(general),
            "agents": .list(agents.map { agent in
                let key = AIAgentAccess.key(agent: agent.id)
                let access = AIAgentAccessStore.shared.access(for: key)
                return .record([
                    "id": .int(agent.id),
                    "key": .string(key),
                    "name": .string(agent.name),
                    "level": .string(access.level.rawValue),
                    "folderCount": .int(access.folders.count),
                ])
            }),
        ])
    }
}
