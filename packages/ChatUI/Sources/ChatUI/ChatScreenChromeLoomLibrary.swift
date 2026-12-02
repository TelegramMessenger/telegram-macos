import Cocoa
import LoomCore
import LoomTelegram

enum ChatScreenChromeLoomLibrary {
    static func make(_ host: @escaping () -> ChatScreenChromeHost?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatScreenChrome])
        libraries.implementAction("chatScreenChrome.tap") { args, _ in
            guard let host = host(), let id = args.first?.asString, let button = ChatScreenChromeHost.Button(rawValue: id) else { return }
            host.onTap?(button)
        }
        libraries.implementAction("chatScreenChrome.longPress") { args, _ in
            guard let host = host(), let id = args.first?.asString, let button = ChatScreenChromeHost.Button(rawValue: id) else { return }
            host.onLongPress?(button)
        }
        libraries.implementAction("chatScreenChrome.tapOverlay") { args, _ in
            guard let host = host(), let name = args.first?.asString else { return }
            host.onOverlay?(name)
        }
        return libraries
    }
}
