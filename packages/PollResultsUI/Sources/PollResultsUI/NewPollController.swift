import Foundation
import LoomCore
import TelegramContext
import TelegramTheme
import InputDataUI

private final class PollDraft: LoomScreenLibrary {
    private var release: (() -> Void)?
    init(_ release: @escaping () -> Void) { self.release = release }
    func close() { release?(); release = nil }
    deinit { close() }
}

public extension NewPollSource {
    func modal(_ chatInteraction: any NewPollChatInteraction, isQuiz: Bool? = nil) -> LoomScreenModal? {
        let media = PollMediaBindings(chatInteraction: chatInteraction, source: self)
        let preset: Value = ["isChannel": .bool(chatInteraction.pollMainPeer?.isChannel ?? false), "isQuiz": isQuiz.map(Value.bool) ?? .null]
        let input = PollComposerInput(peerId: chatInteraction.pollPeerId, preset: preset, attachments: media.attachments.get(),
            prepared: media.prepared, start: media.start, progress: media.progress, uploaded: media.uploaded,
            remove: media.removeMedia, rewrite: media.rewrite, cancelRewrite: media.cancelRewrite, send: media.send, addOption: media.addOption)
        guard let draft = PollResultsHooks.shared.pollComposer?(chatInteraction.pollContext, input) else { return nil }
        var state: [String: Value] = ["session": .string(draft.key)]
        if case let .addOption(_, options) = self { state["existingOptions"] = .list(options.map(Value.string)) }
        return LoomScreens.modal("poll.new", context: chatInteraction.pollContext, state: state, native: ["attachments": media, "draft": PollDraft(draft.close), "images": media.images])
    }
}
