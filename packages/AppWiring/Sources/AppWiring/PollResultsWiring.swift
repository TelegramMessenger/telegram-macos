import ChatHistoryModel
import PollResultsUI

public func pollResultsHooks() -> PollResultsHooks {
    var hooks = PollResultsHooks()
    hooks.generateMedia = { Sender.generateMedia(for: $0, account: $1, isSecretRelated: $2) }
    hooks.pollComposer = { context, input in
        guard let context = context as? any AppAccountContext else { return nil }
        return context.loomAppData.pollComposer(peerId: input.peerId, preset: input.preset, attachments: input.attachments,
            prepared: input.prepared, start: input.start, progress: input.progress, uploaded: input.uploaded,
            remove: input.remove, rewrite: input.rewrite, cancelRewrite: input.cancelRewrite, send: input.send, addOption: input.addOption)
    }
    return hooks
}
