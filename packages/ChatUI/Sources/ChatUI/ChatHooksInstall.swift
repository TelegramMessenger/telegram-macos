import ChatCore
import ChatHeaderPanels
import ChatHistoryModel
import ChatInputPanel
import ChatMessageContent
import HiddenChats
import InputDataUI
import LocalAnimations
import MediaRecorder
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramHelpers
import TelegramMedia
import TelegramUtils

public extension ChatUIHooks {
    mutating func bind(_ data: @escaping (any AccountContextProtocol) -> LoomAppDataAccountBackend?) {
        ChatHeaderPanelsHooks.bindTransfers = { data($0)?.bindTransfers(resource: $1, fetch: $2) ?? ("", {}) }
        ChatInputUIHooks.bindAudio = { data($0)?.bindTransfers(resource: $1, play: $2) ?? ("", {}) }
        ChatHeaderState.MonoforumData.snapshot = { items, peer, monochrome, media in
            LoomAppDataAccountBackend.topicSnapshot(items, peer: peer, monochrome: monochrome, title: { $0.displayTitle }, pin: { $0.chatListIndex.pinningIndex }, media: media)
        }
        sponsoredHistory = { [sponsoredHistory] in data($0)?.sponsoredHistory($1) ?? sponsoredHistory($0, $1) }
        inlineResults = { [inlineResults] in data($0)?.inlineResults ?? inlineResults($0) }
        draftMessages = { [draftMessages] in data($0)?.draftMessages() ?? draftMessages($0) }
    }
}

public extension ChatHistoryModelHooks {
    static func installChat(showAboutCocoonModal: @escaping (any AccountContextProtocol) -> Void = { _ in },
                            getChatInterfaceTempState: @escaping ((any AccountContextProtocol)?, PeerId?, Int64?) -> ChatInterfaceTempState? = { _, _, _ in nil }) {
        install(ChatHistoryModelHooks(showAboutCocoonModal: showAboutCocoonModal, getChatInterfaceTempState: getChatInterfaceTempState, textInputStateContextQueryRange: { state, includeContext in
            textInputStateContextQueryRangeAndType(state, includeContext: includeContext).map { ($0.0, ChatInputContextQueryTypes(rawValue: $0.1.rawValue), $0.2) }
        }, replaceEmojis: { $0.emojiShortcutReplacements(skipping: $1) }, interactiveDiceEmojis: { InteractiveEmojiConfiguration.with(appConfiguration: $0).emojis }, filterVisibleMessages: { account, messages in
            let visibility = HiddenChatsContext.context(for: account).current
            return messages.filter { visibility.isVisible($0) }
        }, expiredStoryMonochromeFile: { LocalAnimatedSticker.expired_story.monochromeFile }, lockdownGeneration: { LockdownContentPolicy.generation },
        effectiveAutoplayMedia: { LockdownContentPolicy.restrictsAutomaticMedia ? LockdownContentPolicy.stillAutoplay : $0 },
        isDownloable: { $0.isDownloable($1) }, toast: { LoomAppUI.toast($0, for: $1.window) }))
    }
}

public extension MediaRecorderHooks {
    static func installChat(recordingNotStored: @escaping (any AccountContextProtocol, Double?) -> Void = { _, _ in },
                            videoNotStored: @escaping (any AccountContextProtocol, Double?, Bool) -> Void = { _, _, _ in }) {
        install(MediaRecorderHooks(setPendingRecording: { interaction, data, analytics, request in
            guard let interaction = interaction as? ChatInteraction else { request?.end(); return }
            interaction.recordingSubmissionPromise.set(data |> map { ($0, analytics, request) })
        }, clearRecordingState: { ($0 as? ChatInteraction)?.update { $0.withoutRecordingState() } }, recordingNotStored: recordingNotStored, videoNotStored: videoNotStored))
    }
}
