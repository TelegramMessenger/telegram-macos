import Cocoa
import TGUIKit
import TelegramContext
import InputDataUI
import LoomCore
import LocalAgent

func AIRoutineEditorController(context: any AccountContextProtocol, routine: LocalAgentRoutine, titles: [Int64: String], saved: @escaping (LocalAgentRoutine) -> Void, delete: @escaping (LocalAgentRoutine) -> Void) -> LoomScreenController? {
    return AIRoutineEditor(context: context, routine: routine, titles: titles, meta: [:], saved: saved, delete: delete) as? LoomScreenController
}

func AIRoutineEditorModal(context: any AccountContextProtocol, routine: LocalAgentRoutine, titles: [Int64: String], saved: @escaping (LocalAgentRoutine) -> Void, delete: @escaping (LocalAgentRoutine) -> Void) -> ModalViewController? {
    let meta: [String: Value] = ["presentation": .string("modal"), "width": .int(400), "closeButton": .bool(true)]
    return AIRoutineEditor(context: context, routine: routine, titles: titles, meta: meta, saved: saved, delete: delete) as? ModalViewController
}

private func AIRoutineEditor(context: any AccountContextProtocol, routine: LocalAgentRoutine, titles: [Int64: String], meta: [String: Value], saved: @escaping (LocalAgentRoutine) -> Void, delete: @escaping (LocalAgentRoutine) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    return LoomScreens.make(.bundled(id: "ai.routine", bundle: .module), environment: environment, account: context, title: AIRoutineText.title(routine), state: routine.loomState(titles: titles), meta: meta, onResult: { value in
        if let result = LocalAgentRoutine(loom: value) {
            saved(result)
        } else if value.asString == "delete" {
            delete(routine)
        }
    })
}
