import Cocoa
import DustLayer
import LoomCore
import LoomTelegram
import LoomUI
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

    static func make(context: any AccountContextProtocol, message: Message) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.viewOnce])
        let player = Player()
        let file = message.anyMedia as? TelegramMediaFile
        let isIncoming = message.isIncoming(context.account, true)
        let audioVoiceFlags = file?.attributes.compactMap { attribute -> Value? in
            guard case let .Audio(isVoice, _, _, _, _) = attribute else { return nil }
            return .bool(isVoice)
        } ?? []
        let state: [String: Value] = ["audioVoiceFlags": .list(audioVoiceFlags), "incoming": .bool(isIncoming)]

        libraries.implementSource("viewOnce.exists") { _, _, update in
            let messageView = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: message.id))
            let disposable = (messageView |> deliverOnMainQueue).startStrict(next: { value in
                update(.bool(value != nil))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("viewOnce.consume") { _, _ in
            guard file.map({ lockdownFileRule($0, scope: .extended) != .never }) ?? true else { return }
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
            let control = SingleTimeMediaControl(context: context, message: message, file: file,
                                                 isVoice: element.style.image == "viewOnce:voice", isIncoming: isIncoming, changed: changed)
            player.control = control
            return control
        }
        return (state, libraries, media)
    }
}

private final class SingleTimeMediaControl: LoomNativeControl {
    let mediaView: View & SingleTimeMediaPlayback

    var view: NSView { mediaView }

    init(context: any AccountContextProtocol, message: Message, file: TelegramMediaFile?, isVoice: Bool, isIncoming: Bool, changed: @escaping (Value) -> Void) {
        let finished: (NSView) -> Void = { _ in
            changed(.string("finished"))
        }
        if isVoice, let file {
            let voiceView = SingleTimeVoiceView(frame: NSMakeRect(0, 0, 220, 60))
            voiceView.didFinish = finished
            voiceView.set(media: file, isIncoming: isIncoming, context: context)
            mediaView = voiceView
        } else {
            let videoView = SingleTimeVideoView(frame: NSMakeRect(0, 0, 250, 250))
            videoView.didFinish = finished
            if let file {
                videoView.set(media: file, message: message, isIncoming: isIncoming, context: context)
            }
            mediaView = videoView
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}
