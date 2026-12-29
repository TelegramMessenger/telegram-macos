import AppWiring
import ChatCore
import ChatModeTypes
import ChatUI

enum StartChat {
    static func install(_ windows: ChatWindows<StartShared, StartContext>) {
        installEntertainment()
        AppHooks.installMediaRecorder()
        AppHooks.installChat()
        AppHooks.installProfile()
        ChatLoomScreens.register()
    }
}
