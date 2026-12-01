#if DEBUG
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import PerfLab

internal enum AgentBackendProbe {
    private static var disposables: DisposableSet?

    static func start<Context: AccountContextProtocol>(context: Context, configuration: PerfLabConfiguration) {
        let disposables = DisposableSet()
        self.disposables = disposables
        Queue.mainQueue().after(configuration.double("-PerfLabStartDelay", 6.0), {
            let engine = context.engine
            let ids = (context.appConfiguration.data?["agent_bot_ids"] as? [Any] ?? []).compactMap { value -> Int64? in
                if let value = value as? NSNumber { return value.int64Value }
                if let value = value as? String { return Int64(value) }
                return nil
            }
            let providers = result(engine.agent.providers(), describe: { providers in
                ["providers": providers.map { ["id": $0.id, "title": $0.title, "vendor": $0.vendor] }]
            })
            let settings = result(engine.agent.settings(), describe: { settings in
                ["connectedProviders": settings.keys.map(\.provider), "activeProvider": settings.activeProvider as Any? ?? NSNull()]
            })
            let cached = context.account.postbox.transaction { transaction -> [EnginePeer] in
                return ids.compactMap { id in
                    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
                    return transaction.getPeer(peerId).map(EnginePeer.init)
                }
            }
            let username = configuration.string("-PerfLabAgentUsername", "agent")
            let resolved = engine.peers.resolvePeerByName(name: username, referrer: nil, ageLimit: 0)
            |> filter { result in
                if case .result = result { return true }
                return false
            }
            |> take(1)
            |> map { result -> EnginePeer? in
                if case let .result(peer) = result { return peer }
                return nil
            }
            |> timeout(30.0, queue: .mainQueue(), alternate: .single(nil))
            disposables.add((combineLatest(providers, settings, cached, resolved)
            |> take(1)
            |> deliverOnMainQueue).start(next: { providers, settings, cached, resolved in
                var peers = cached
                if let resolved, !peers.contains(where: { $0.id == resolved.id }) {
                    peers.append(resolved)
                }
                var report: [String: Any] = [
                    "timestamp": ISO8601DateFormatter().string(from: Date()),
                    "testingEnvironment": context.account.testingEnvironment,
                    "configuredAgentBotIds": ids,
                    "agent.getProviders": providers,
                    "agent.getSettings": settings,
                    "peers": peers.map { peer -> [String: Any] in
                        var data: [String: Any] = ["id": peer.id.id._internalGetInt64Value(), "username": peer.addressName as Any? ?? NSNull(), "configuredAgent": ids.contains(peer.id.id._internalGetInt64Value())]
                        if case let .user(user) = peer {
                            data["isBot"] = user.botInfo != nil
                            data["canManageBots"] = user.botInfo?.flags.contains(.canManageBots) == true
                        }
                        return data
                    }
                ]
                let agents = peers.filter { ids.contains($0.id.id._internalGetInt64Value()) }
                let botUsername = configuration.string("-PerfLabAgentCreateBotUsername", "")
                guard !botUsername.isEmpty else {
                    save(report, configuration: configuration)
                    return
                }
                guard providers["status"] as? String == "ok", settings["status"] as? String == "ok",
                      let manager = resolved ?? agents.first,
                      case let .user(user) = manager, user.botInfo?.flags.contains(.canManageBots) == true else {
                    report["bots.createBot"] = ["status": "skipped", "reason": "Agent RPC access and a manager bot with canManageBots are required"]
                    save(report, configuration: configuration)
                    return
                }
                let title = configuration.string("-PerfLabAgentCreateBotTitle", "AI Test")
                disposables.add((engine.peers.createBot(name: title, username: botUsername, managerPeerId: manager.id, viaDeeplink: true)
                |> timeout(45.0, queue: .mainQueue(), alternate: .fail(.generic))
                |> deliverOnMainQueue).start(next: { peer in
                    report["bots.createBot"] = ["status": "ok", "id": peer.id.id._internalGetInt64Value(), "username": peer.addressName as Any? ?? NSNull()]
                    save(report, configuration: configuration)
                }, error: { error in
                    report["bots.createBot"] = ["status": "error", "error": String(describing: error)]
                    save(report, configuration: configuration)
                }))
            }))
        })
    }

    private static func result<T>(_ signal: Signal<T, EngineAgentError>, describe: @escaping (T) -> [String: Any]) -> Signal<[String: Any], NoError> {
        return signal
        |> map { value -> [String: Any] in
            var data = describe(value)
            data["status"] = "ok"
            return data
        }
        |> `catch` { error -> Signal<[String: Any], NoError> in
            return .single(["status": "error", "error": String(describing: error)])
        }
        |> timeout(30.0, queue: .mainQueue(), alternate: .single(["status": "timeout"]))
    }

    private static func save(_ report: [String: Any], configuration: PerfLabConfiguration) {
        do {
            try FileManager.default.createDirectory(at: configuration.outputDirectory, withIntermediateDirectories: true)
            let url = configuration.outputDirectory.appendingPathComponent("agent-backend-\(configuration.label).json")
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("AgentBackendProbe: failed to save report: %@", String(describing: error))
        }
    }
}
#endif
