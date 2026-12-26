import ChatModeTypes
import Foundation
import LoomCore
import InputDataUI
import TelegramEngineBackend

public final class PollScreen: LoomBoundLibrary {
    private let media: PollMediaBindings
    private let state: [String: Value]
    private var release: (() -> Void)?

    public init?(_ arguments: LoomScreenArguments) {
        guard let chatInteraction: any PollChatInteraction = arguments.native("interaction"), let source: ChatPollSource = arguments.native("source"),
              let context = arguments.context as? any LoomAppDataAccountProviding else { return nil }
        let media = PollMediaBindings(chatInteraction: chatInteraction, source: source)
        var isQuiz: Bool?, options: [String]?
        switch source {
        case .new: break
        case let .setup(quiz): isQuiz = quiz
        case let .addOption(_, existing): options = existing
        }
        let preset: Value = ["isChannel": .bool(arguments.native("isChannel") ?? false), "isQuiz": isQuiz.map(Value.bool) ?? .null]
        let draft = context.loomAppData.pollComposer(peerId: chatInteraction.peerId, preset: preset, attachments: media.attachments.get(),
            prepared: media.prepared, start: media.start, progress: media.progress, uploaded: media.uploaded,
            remove: media.removeMedia, rewrite: media.rewrite, cancelRewrite: media.cancelRewrite, send: media.send, addOption: media.addOption)
        (self.media, release) = (media, draft.close)
        state = ["session": .string(draft.key), "existingOptions": options.map { .list($0.map(Value.string)) } ?? .null]
    }

    deinit { close() }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(state) { $1 }
        screen.images = media.images
    }

    public func attach(_ screen: LoomScreenController) { media.attach(screen) }

    public func close() {
        media.stop()
        release?()
        release = nil
    }
}
