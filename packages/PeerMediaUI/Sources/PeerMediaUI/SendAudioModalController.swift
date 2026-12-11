import AudioPlayerCore
import InputDataUI
import SwiftSignalKit
import TGUIKit
import TelegramContext

public func SendAudioModalController(context: any AccountContextProtocol, chatInteraction: any PeerMediaChatInteraction, audioPlayer: Signal<APController?, NoError>) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = SendAudioLoomLibrary.make(context: context, chatInteraction: chatInteraction, audioPlayer: audioPlayer)
    return LoomScreens.make(.bundled(id: "peermedia.sendaudio", bundle: .module), environment: environment, account: context, libraries: screen.libraries, media: screen.media, images: screen.images, onResult: screen.onResult) as? ModalViewController
}
