import Foundation
import LoomCore
import LoomTelegram
import LoomUI

let chatInputLoomModules: LoomModuleResolver = {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { root.deleteLastPathComponent() }
    return LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom"))
}()

let chatInputPartLibraries = [
    LoomTelegramLibraries.chatInputAttach,
    LoomTelegramLibraries.chatInputAI,
    LoomTelegramLibraries.chatInputExpand,
    LoomTelegramLibraries.chatInputBotMenu,
    LoomTelegramLibraries.chatInputActions,
    LoomTelegramLibraries.chatInputSend,
    LoomTelegramLibraries.chatInputState,
    LoomTelegramLibraries.chatInputSelection,
    LoomTelegramLibraries.chatInputSendAs,
    LoomTelegramLibraries.chatInputRecording,
    LoomTelegramLibraries.chatInputActionChips,
    LoomTelegramLibraries.chatInputDictation,
]

func chatInputCallRegistry(_ record: @escaping (String, [Value]) -> Void) -> LoomLibraries {
    let libraries = LoomTelegramLibraries.registry()
    for library in chatInputPartLibraries {
        for function in library.functions where function.kind == .action {
            let name = function.name
            libraries.implementAction(name) { args, _ in record(name, args) }
        }
    }
    return libraries
}

final class ChatInputCallLog {
    var calls: [(String, [Value])] = []

    func registry() -> LoomLibraries {
        chatInputCallRegistry { [weak self] name, args in self?.calls.append((name, args)) }
    }
}
