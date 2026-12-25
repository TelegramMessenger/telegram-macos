import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCoreBackend
import TelegramMedia

func installChannelAdminUIHooks() {
    AppActions.register(.channelAdminPlayAudio) { context, audio in showInlineAudioPlayer(audio, context) }
}
