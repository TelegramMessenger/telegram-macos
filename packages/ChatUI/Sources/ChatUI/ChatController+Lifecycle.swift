import TelegramCore
import Postbox
import SwiftSignalKit
import HiddenChats

extension ChatController {
    func cleanup() {
        if didCleanup {
            return
        }
        didCleanup = true
        cancelAlwaysUseAIRequest()
        alwaysUseAIRequestDisposable.dispose()
        chatInteraction.invalidateDeferredSendActions()

        cancelHeavyScroll()
        readMetricsManager?.finalizeAll()
        failedMessageEventsDisposable.dispose()
        historyDisposable.dispose()
        updatedChannelParticipants.dispose()
        messageActionCallbackDisposable.dispose()
        appearanceSubscriptions.dispose()
        presentationUpdatesDisposable.dispose()
        contextQueryState?.1.dispose()
        self.urlPreviewQueryState?.1.dispose()
        messagesActionDisposable.dispose()
        unblockDisposable.dispose()
        updatePinnedDisposable.dispose()
        tonAddressMenuDisposable.dispose()
        reportPeerDisposable.dispose()
        focusMessageDisposable.dispose()
        context.addRecentlyUsedPeer(peerId: chatInteraction.peerId)
        chatUnreadMentionCountDisposable.dispose()
        context.account.viewTracker.endMessageCounterContext(context: ObjectIdentifier(self).hashValue)
        navigationActionDisposable.dispose()
        messageIndexDisposable.dispose()
        dateDisposable.dispose()
        interactiveReadingDisposable.dispose()
        interactiveReadReactionsDisposable.dispose()
        replyMessageDisposable.dispose()
        deleteChatDisposable.dispose()
        loadSelectionMessagesDisposable.dispose()
        updateMediaDisposable.dispose()
        editCurrentMessagePhotoDisposable.dispose()
        editedMessageRemovalDisposable.dispose()
        selectMessagePollOptionDisposables.dispose()
        sidebarFocusDisposable.dispose()
        forumMemberSelectionDisposable.dispose()
        chatInteraction.presentation.recordingState?.cancel()
        slowModeDisposable.dispose()
        forwardMessagesDisposable.dispose()
        shiftSelectedDisposable.dispose()
        updateUrlDisposable.dispose()
        loadThreadDisposable.dispose()
        updateChatLocationThreadDisposable.dispose()
        recordActivityDisposable.dispose()
        tempImportersContextDisposable.dispose()
        peekDisposable.dispose()
        transcribeDisposable.dispose()
        localVoiceTranscriptionRequests.values.forEach { $0.dispose() }
        inputSwapDisposable.dispose()
        presentationDisposable.dispose()
        codeSyntaxHighlightDisposables.values.forEach { $0.dispose() }
        newTopicEventsDisposable.dispose()
        _ = previousView.swap(nil)
        // Release the held Appearance immediately. The big history-transition
        // combineLatest closure captures this Atomic; even after disposing
        // `historyDisposable`, the closure can briefly outlive cleanup() on
        // its dispatch queue and would otherwise keep the Appearance alive.
        _ = previousAppearance.swap(nil)

        removeCaptureExclusion()
    }

    func releaseHiddenChat() {
        let context = self.context
        let peerId = chatLocation.peerId
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let realPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        _ = HiddenChatsContext.context(for: context.account).releaseFromMain(peerId).start()
        _ = (realPeer |> deliverOnMainQueue).start(next: { peer in
            if case let .channel(channel)? = peer, channel.participationStatus != .member {
                joinChannel(context: context, peerId: peerId, analyticsContext: analyticsContext)
            }
            context.bindings.rootNavigation().push(ChatController.makePage(context: context, chatLocation: .peer(peerId)))
        })
    }
}
