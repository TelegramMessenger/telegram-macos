import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import SwiftSignalKit
import LoomCore
import LocalAgent

public enum AIAssistantGroupLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("ai.groupAgents") { args, _, update in
            guard let revision = args.first?.asInt else { return {} }
            let disposable = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents in
                update(.record([
                    "revision": .int(revision),
                    "items": .list(agents.map { .record(["id": .int($0.id), "name": .string($0.name)]) }),
                    "error": .null,
                ]))
            }, error: { error in
                update(.record(["revision": .int(revision), "items": .null, "error": .string(AIAssistantChatContents.describe(error))]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("ai.openAgentCreator") { args, call in
            guard let event = args.first?.asString, let view = call.origin as? NSView, let window = view.window as? Window,
                  let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol else { return }
            let disposable = MetaDisposable()
            var saving = false
            let save: AIAssistantAgentSave = { name, instructions, callNotes, completion in
                guard !saving else { return }
                saving = true
                disposable.set(AIAssistantStoreAgent(id: nil, name: name, instructions: instructions, callNotes: callNotes).start(next: { saved in
                    completion(nil)
                    call.send(event, [.int(saved.id)])
                }, error: { error in
                    saving = false
                    completion(AIAssistantChatContents.describe(error))
                }))
            }
            guard let modal = LoomScreens.modal(
                "ai.agent.new",
                context: context,
                state: AIAssistantAgentEditorLoomLibrary.state(for: nil),
                native: ["save": save]
            ) else { return }
            modal.onDeinit = { disposable.dispose() }
            showModal(with: modal, for: window)
        }

        libraries.implementAction("ai.createGroup") { args, call in
            guard args.count == 3, let event = args[0].asString, let name = args[1].asString, let ids = args[2].asList,
                  let view = call.origin as? NSView, let context = LoomScreenController.owner(of: view)?.account as? any AccountContextProtocol else { return }
            AIAssistantChats.shared(context: context).createGroup(name: name, members: ids.compactMap(\.asInt)) { error in
                call.send(event, [error.map(Value.string) ?? .null])
            }
        }
    }
}
