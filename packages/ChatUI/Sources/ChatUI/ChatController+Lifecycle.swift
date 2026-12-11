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
        alwaysUseAISettingsDisposable.dispose()
        chatInteraction.invalidateDeferredSendActions()

        cancelHeavyScroll()
        readMetricsManager?.finalizeAll()
        failedMessageEventsDisposable.dispose()
        historyDisposable.dispose()
        peerDisposable.dispose()
        updatedChannelParticipants.dispose()
        readHistoryDisposable.dispose()
        messageActionCallbackDisposable.dispose()
        sentMessageEventsDisposable.dispose()
        proccessingMessageEventsDisposable.dispose()
        presentationUpdatesDisposable.dispose()
        contextQueryState?.1.dispose()
        self.urlPreviewQueryState?.1.dispose()
        botCallbackAlertMessageDisposable?.dispose()
        layoutDisposable.dispose()
        peerInputActivitiesDisposable.dispose()
        actionChipsDisposable.dispose()
        connectionStatusDisposable.dispose()
        messagesActionDisposable.dispose()
        unblockDisposable.dispose()
        updatePinnedDisposable.dispose()
        tonAddressMenuDisposable.dispose()
        reportPeerDisposable.dispose()
        focusMessageDisposable.dispose()
        context.addRecentlyUsedPeer(peerId: chatInteraction.peerId)
        chatUnreadMentionCountDisposable.dispose()
        navigationActionDisposable.dispose()
        messageIndexDisposable.dispose()
        dateDisposable.dispose()
        interactiveReadingDisposable.dispose()
        interactiveReadReactionsDisposable.dispose()
        interactiveReadStateDisposable.dispose()
        replyMessageDisposable.dispose()
        deleteChatDisposable.dispose()
        loadSelectionMessagesDisposable.dispose()
        updateMediaDisposable.dispose()
        editCurrentMessagePhotoDisposable.dispose()
        editedMessageRemovalDisposable.dispose()
        selectMessagePollOptionDisposables.dispose()
        monoforumTopicsDisposable.dispose()
        sidebarFocusDisposable.dispose()
        forumMemberSelectionDisposable.dispose()
        chatInteraction.presentation.recordingState?.cancel()
        slowModeDisposable.dispose()
        slowModeInProgressDisposable.dispose()
        forwardMessagesDisposable.dispose()
        shiftSelectedDisposable.dispose()
        hasScheduledMessagesDisposable.dispose()
        updateUrlDisposable.dispose()
        pollChannelDiscussionDisposable.dispose()
        loadThreadDisposable.dispose()
        updateChatLocationThreadDisposable.dispose()
        recordActivityDisposable.dispose()
        suggestionsDisposable.dispose()
        tempImportersContextDisposable.dispose()
        sendAsPeersDisposable.dispose()
        peekDisposable.dispose()
        transcribeDisposable.dispose()
        localVoiceTranscriptionRequests.values.forEach { $0.dispose() }
        inputSwapDisposable.dispose()
        keepMessageCountersSyncrhonizedDisposable?.dispose()
        liveTranslateDisposable.dispose()
        presentationDisposable.dispose()
        keepSavedMessagesSyncrhonizedDisposable?.dispose()
        keepShortcutDisposable.dispose()
        networkSpeedEventsDisposable?.dispose()
        titleUpdateDisposable.dispose()
        preloadPersonalChannel.dispose()
        codeSyntaxHighlightDisposables.values.forEach { $0.dispose() }
        premiumOrStarsRequiredDisposable.dispose()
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
        let chatLocation = self.chatLocation
        let peerId = chatLocation.peerId
        let analyticsContext = self.chatInteraction.captureAnalyticsContext()
        let realPeer = context.account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(peerId)
        }
        _ = HiddenChatsContext.context(for: context.account).releaseFromMain(peerId).start()
        _ = (realPeer |> deliverOnMainQueue).start(next: { peer in
            if let channel = peer as? TelegramChannel, channel.participationStatus != .member {
                joinChannel(context: context, peerId: peerId, analyticsContext: analyticsContext)
            }
            context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId)))
        })
    }
}
