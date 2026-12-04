import Cocoa
import InputDataUI
import LocalAgent
import LoomCore
import LoomTelegram

enum AIAssistantAgentEditorLoomLibrary {
    static func state(for agent: LocalAgentCustomAgent?, callNotesSupported: Bool = AIAssistantCallRecorder.isSupported) -> [String: Value] {
        let otherCallAgent = AIAssistantCallListener.agentId.map { $0 != agent?.id } ?? false
        if let agent {
            let isCallAgent = AIAssistantCallListener.agentId == agent.id
            return [
                "name": .string(agent.name),
                "instructions": .string(agent.instructions),
                "callNotes": .bool(isCallAgent),
                "showsCallNotes": .bool(callNotesSupported && isCallAgent),
                "otherCallAgent": .bool(otherCallAgent),
            ]
        }
        return [
            "callNotesSupported": .bool(callNotesSupported),
            "otherCallAgent": .bool(otherCallAgent),
        ]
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
