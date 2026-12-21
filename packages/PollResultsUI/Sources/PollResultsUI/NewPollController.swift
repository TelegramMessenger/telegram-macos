import Foundation
import LoomCore
import TelegramContext
import TelegramTheme
import InputDataUI

private final class PollDraft {
    var close: (() -> Void)?
    init(_ close: @escaping () -> Void) { self.close = close }
    func finish() { close?(); close = nil }
    deinit { finish() }
}

extension PollResultsLoomScreens {
    static func composer(_ environment: LoomUIEnvironment, _ args: LoomScreenArguments) -> LoomScreenConfiguration? {
        guard let context = args.context, let chatInteraction: any NewPollChatInteraction = args.native("chatInteraction") else { return nil }
        let source: NewPollSource = args.native("source") ?? .new
        let media = PollMediaBindings(chatInteraction: chatInteraction, source: source)
        let preset: Value = ["isChannel": .bool(chatInteraction.pollMainPeer?.isChannel ?? false), "isQuiz": args.state["isQuiz"] ?? .null]
        let input = PollComposerInput(peerId: chatInteraction.pollPeerId, preset: preset, attachments: media.attachments.get(),
            prepared: media.prepared, start: media.start, progress: media.progress, uploaded: media.uploaded,
            remove: media.removeMedia, rewrite: media.rewrite, cancelRewrite: media.cancelRewrite, send: media.send, addOption: media.addOption)
        guard let draft = PollResultsHooks.shared.pollComposer?(context, input) else { return nil }
        let existing: [String]?
        switch source {
        case .new: existing = nil
        case let .addOption(_, options): existing = options
        }
        let lifetime = PollDraft(draft.close)
        return LoomScreenConfiguration(state: ["session": .string(draft.key), "existingOptions": existing.map { .list($0.map(Value.string)) } ?? .null],
            images: media.images, meta: ["analytics": existing == nil ? "chat.poll_create" : "chat.poll_add_option"], onClose: {
                media.stop()
                lifetime.finish()
            }, configure: { controller in
                media.screen = (controller as? LoomScreenModal)?.screen
                media.screen?.onPublish = media.publish
            })
    }
}
