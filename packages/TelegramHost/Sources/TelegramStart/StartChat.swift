import AppWiring
import Foundation
import ChatCore
import ChatInputPanel
import ChatModeTypes
import ChatUI
import EntertainmentUI
import InAppSettings
import InputDataUI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia

enum StartChat {
    static func install(_ windows: ChatWindows<StartShared, StartContext>) {
        ChatInputUIHooks.wallet = ChatInputWalletHooks()
        installEntertainment()
        AppHooks.installMediaRecorder()
        AppHooks.installChat()
        AppHooks.installProfile()
        ChatLoomScreens.register()
    }
}
