import Cocoa
import InputDataUI
import LocalAgent
import LoomCore
import LoomTelegram

enum AIAssistantAgentEditorLoomLibrary {
    static func state(for agent: LocalAgentCustomAgent?, callNotesSupported: Bool = AIAssistantCallRecorder.isSupported) -> [String: Value] {
        var state: [String: Value] = [
            "callNotesSupported": .bool(callNotesSupported),
            "callAgentId": AIAssistantCallListener.agentId.map(Value.int) ?? .null,
        ]
        if let agent {
            state["agentId"] = .int(agent.id)
            state["name"] = .string(agent.name)
            state["instructions"] = .string(agent.instructions)
        }
        return state
    }

    static func make(save: @escaping AIAssistantAgentSave) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("aiAgentEditor.save") { args, call in
            guard args.count == 3 else { return }
            save(args[0].text, args[1].text, args[2].isTruthy) { error in
                call.send("saved", [error.map(Value.string) ?? .null])
            }
        }
        libraries.implementAction("aiAgentEditor.openTemplate") { args, call in
            guard args.count == 2, case let .record(record) = args[1], let view = call.origin as? NSView,
                  let root = LoomScreenController.owner(of: view) else { return }
            var state: [String: Value] = [:]
            for (key, value) in record { state[key] = value }
            guard let page = LoomScreens.page("ai.agent.basic", from: root, state: state) else { return }
            page.titleText = args[0].text
            root.pushPage(page, event: "created")
        }
        return libraries
    }
}
