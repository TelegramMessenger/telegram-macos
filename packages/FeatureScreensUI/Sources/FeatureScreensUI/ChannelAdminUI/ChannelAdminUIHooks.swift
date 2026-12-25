import LoomUI
import Postbox
import TelegramCore
import TelegramContext
import TelegramMedia
import SwiftSignalKit

public extension AppAction where Input == APController, Output == Void {
    static var channelAdminPlayAudio: Self { .init("channelAdmin.playAudio") }
}
