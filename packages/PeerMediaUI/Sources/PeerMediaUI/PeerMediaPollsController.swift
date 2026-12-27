import FeatureNavigation
import AppAnalytics
import ChatHistoryModel
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext

func pollsTab(_ context: any AccountContextProtocol, _ peerId: PeerId, _ isEmbeddedInProfile: Bool, _ profileTheme: Signal<ProfileColors?, NoError>, _ analyticsContext: AnalyticsContext) -> LoomScreenConfiguration? {
    let driver = PeerMediaChatRowsDriver(
        context: context,
        peerId: peerId,
        isEmbeddedInProfile: isEmbeddedInProfile,
        profileTheme: profileTheme,
        analyticsContext: analyticsContext,
        config: .init(chatLocation: .peer(peerId), mode: .history, isSavedMessages: false, tag: .polls, scrollTopEvent: "pollsScrollTop", voteEvent: "pollsVote", closeEvent: "pollsClose", revealEvent: "pollsReveal", voteFailedEvent: "pollsVoteFailed")
    )
    driver.buildPayload = { [weak driver] presentation in
        guard let driver else { return ([], { _ in .null }) }
        let chatEntries: [ChatHistoryEntry] = driver.page.map { page in
            messageEntries(page.history.entries, renderType: presentation.bubbled ? .bubble : .list, pollAnswersLoading: driver.answers, groupingPhotos: false, chatTheme: presentation, mediaRevealed: driver.revealed, automaticDownload: page.initialData.autodownloadSettings, accountPeerId: driver.context.peerId, contentConfig: driver.context.contentConfig).reversed()
        } ?? []
        let hasPage = driver.page != nil
        return (chatEntries, { ids in
            .record([
                "ready": .bool(true),
                "rows": hasPage ? .list(ids) : .null,
                "bubbled": .bool(presentation.bubbled),
                "embeddedInProfile": .bool(isEmbeddedInProfile),
            ])
        })
    }
    return driver.configuration()
}
