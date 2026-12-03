import Cocoa
import DustLayer
import LoomCore
import LoomTelegram
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

enum SingleTimeMediaLoomLibrary {
    private final class Player {
        weak var control: SingleTimeMediaControl?
    }

    static func isVoice(_ message: Message) -> Bool {
        (message.anyMedia as? TelegramMediaFile)?.isVoice ?? false
    }

    static func make(context: any AccountContextProtocol, message: Message) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.viewOnce])
        let player = Player()

        libraries.implementSource("viewOnce.exists") { _, _, update in
            let exists = context.account.postbox.messageView(message.id) |> map { $0.message != nil } |> deliverOnMainQueue
            let disposable = exists.startStrict(next: { value in
                update(.bool(value))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("viewOnce.consume") { _, _ in
            guard (message.anyMedia as? TelegramMediaFile).map({ lockdownFileRule($0, scope: .extended) != .never }) ?? true else { return }
            _ = context.engine.messages.markMessageContentAsConsumedInteractively(messageId: message.id).start()
        }
        libraries.implementAction("viewOnce.stop") { _, _ in
            player.control?.mediaView.stopAndClose()
        }
        libraries.implementAction("viewOnce.dust") { _, _ in
            guard let view = player.control?.mediaView, !TelegramUtilsHooks.shared.isLite(.animations) else { return }
            ApplyDustAnimation(for: view)
        }

        let media: LoomNativeControlFactory = { element, changed in
            guard element.style.image.hasPrefix("viewOnce:") else { return nil }
            let control = SingleTimeMediaControl(context: context, message: message, changed: changed)
            player.control = control
            return control
        }
        return (libraries, media)
    }
}

private final class SingleTimeMediaControl: LoomNativeControl {
    let mediaView: View & SingleTimeMediaPlayback

    var view: NSView { mediaView }

    init(context: any AccountContextProtocol, message: Message, changed: @escaping (Value) -> Void) {
        let isIncoming = message.isIncoming(context.account, true)
        let finished: (NSView) -> Void = { _ in
            changed(.string("finished"))
        }
        if let media = message.anyMedia as? TelegramMediaFile, media.isVoice {
            let voiceView = SingleTimeVoiceView(frame: NSMakeRect(0, 0, 220, 60))
            voiceView.didFinish = finished
            voiceView.set(media: media, isIncoming: isIncoming, context: context)
            mediaView = voiceView
        } else {
            let videoView = SingleTimeVideoView(frame: NSMakeRect(0, 0, 250, 250))
            videoView.didFinish = finished
            if let media = message.anyMedia as? TelegramMediaFile {
                videoView.set(media: media, message: message, isIncoming: isIncoming, context: context)
            }
            mediaView = videoView
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}
