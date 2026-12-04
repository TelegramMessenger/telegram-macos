import Cocoa
import LoomCore
import LoomTelegram

enum ChatInputDisallowLoomLibrary {
    static func make(_ host: @escaping () -> ChatInputDocumentHost?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputDisallow])
        libraries.implementAction("chatInputDisallow.tap") { _, _ in
            host()?.onDisallow?()
        }
        return libraries
    }
}
