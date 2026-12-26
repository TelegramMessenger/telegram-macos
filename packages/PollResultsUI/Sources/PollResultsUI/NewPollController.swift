import ChatModeTypes
import Foundation
import LoomCore
import InputDataUI
import TelegramEngineBackend

private final class PollDraft: LoomScreenLibrary {
    private var release: (() -> Void)?
    init(_ release: @escaping () -> Void) { self.release = release }
    func close() { release?(); release = nil }
    deinit { close() }
}

public extension ChatPollSource {
    func modal(_ chatInteraction: any NewPollChatInteraction) -> LoomScreenModal? {
        guard let context = chatInteraction.pollContext as? any LoomAppDataAccountProviding else { return nil }
        var isQuiz: Bool?
        if case let .setup(quiz) = self { isQuiz = quiz }
        let media = PollMediaBindings(chatInteraction: chatInteraction, source: self)
        let preset: Value = ["isChannel": .bool(chatInteraction.pollMainPeer?.isChannel ?? false), "isQuiz": isQuiz.map(Value.bool) ?? .null]
        let draft = context.loomAppData.pollComposer(peerId: chatInteraction.pollPeerId, preset: preset, attachments: media.attachments.get(),
            prepared: media.prepared, start: media.start, progress: media.progress, uploaded: media.uploaded,
            remove: media.removeMedia, rewrite: media.rewrite, cancelRewrite: media.cancelRewrite, send: media.send, addOption: media.addOption)
        var state: [String: Value] = ["session": .string(draft.key)]
        if case let .addOption(_, options) = self { state["existingOptions"] = .list(options.map(Value.string)) }
        return LoomScreens.modal("poll.new", context: chatInteraction.pollContext, state: state, native: ["attachments": media, "draft": PollDraft(draft.close), "images": media.images])
    }
}
