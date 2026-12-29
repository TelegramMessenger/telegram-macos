import AppAnalytics
import ChatModeTypes
import HiddenChats
import TelegramCore
import TelegramContext

extension ChatMediaLayoutParameters: GalleryContentInteractions {}

public extension ChatInteraction {
    func openGallery(_ message: EngineRawMessage, type: GalleryAppearType = .alone, from source: ChatLoomHistoryModel? = nil, interactions: ChatMediaLayoutParameters? = nil) {
        let context = interactionContext
        let holder = type == .alone ? nil : contextHolder()
        let type = type == .history && HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(message.id.peerId) ? .alone : type
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: captureAnalyticsContext()).restricting(peerId: message.id.peerId)
        origin = origin.restricting(peerId: chatLocation.peerId)
        var messages = [message]
        switch type {
        case let .messages(group): messages += group
        case .secret: origin = Analytics.shared.unresolvedContext()
        default: break
        }
        origin = origin.restricting(messages: messages)
        let session = origin.beginPresentation()
        defer { session.end() }
        context.openGallery(.message(message, type: type, mode: mode, location: chatLocation, holder: holder, cachedData: presentation.cachedData, analyticsContext: origin), from: source, interactions: interactions)
    }
}
