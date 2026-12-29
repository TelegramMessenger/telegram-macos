import AppWiring
import Foundation
import ChatCore
import ChatModeTypes
import ChatUI
import EntertainmentUI
import LoomUI
import SwiftSignalKit
import TelegramCore

enum StartChat {
    static func install(_ windows: ChatWindows<StartShared, StartContext>) {
        installEntertainment()
        AppHooks.installMediaRecorder()
        AppHooks.installChat()
        AppHooks.installProfile()
        ChatLoomScreens.register()
    }
}
