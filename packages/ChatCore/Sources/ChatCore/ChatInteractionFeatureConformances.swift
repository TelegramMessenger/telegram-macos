import AppAnalytics
import ChatInputText; import ChatPermissions
import FeatureNavigation; import InputDataUI; import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import ChatModeTypes

extension ChatInteraction: ChatInteractionProtocol {
    public var presentationPeer: EngineRawPeer? {
        return self.presentation.peer
    }
    public var presentationCachedData: (any EngineCachedPeerData)? {
        return self.presentation.cachedData
    }
    public var presentationSlowMode: SlowMode? {
        return self.presentation.slowMode
    }
    public var presentationCanSchedule: Bool { peerId.toInt64() != 0 && presentation.canSchedule }
    public var presentationIsNormalState: Bool {
        return self.presentation.state == .normal
    }
    public var stickerPresentationUpdates: Signal<ChatStickerPresentation, NoError> {
        presentationUpdates |> map { update in
            let state = update.value
            let restriction = state.peer.flatMap { permissionText(from: $0, for: .banSendStickers, cachedData: state.cachedData) }
            return ChatStickerPresentation(restriction: restriction,
                                           canSchedule: state.canSchedule)
        }
    }
    public func sendFile(_ file: TelegramMediaFile, silent: Bool, query: String?, scheduled: Bool, collectionId: EngineItemCollectionId?) {
        self.sendAppFile(file, silent, query, scheduled, collectionId, nil, nil)
    }
    public func sendFile(_ file: TelegramMediaFile, silent: Bool, scheduled: Bool, analyticsContext: AnalyticsContext) {
        sendAppFileObserved(file, silent, nil, scheduled, nil, nil, nil, analyticsContext: analyticsContext)
    }
    public func sendCreatedSticker(_ file: TelegramMediaFile, analyticsContext: AnalyticsContext, request: AnalyticsStickerSendRequest?) {
        if let sendCreatedStickerWithAnalytics { return sendCreatedStickerWithAnalytics(file, analyticsContext, request) }
        request?.end()
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { sendFile(file, silent: false, query: nil, scheduled: false, collectionId: nil) }
    }
    public func setIsEmojiSection(_ value: Bool) {
        self.update({ $0.withUpdatedIsEmojiSection(value) })
    }
}

extension ChatInteraction {
    public func sendPaidMedias(_ medias: [EngineRawMedia], _ caption: ChatTextInputState = ChatTextInputState(), silent: Bool = false, sent: @escaping () -> Void = {}) {
        let send: (Schedule?) -> Void = { [weak self] in self?.sendMedias(medias, caption, medias.count > 1, nil, silent, $0, false, nil, false) }
        guard medias.allSatisfy({ peer?.canSendMessage(mode.isThreadMode, media: $0, threadData: presentation.threadInfo, cachedData: presentation.cachedData) != false }) else { return send(nil) }
        confirmChatPaidMessages(self, count: medias.count, analyticsContext: captureAnalyticsContext(), invoke: { [weak self] in
            self?.withScheduleDate { schedule in send(schedule); sent() }
        })
    }

    public var photoStickerSender: ((String) -> Void)? {
        let sticker = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        guard peer != nil, presentation.sendRefusal(for: sticker) == nil else { return nil }
        return { [weak self] path in
            guard let self else { return }
            confirmChatPaidMessages(self, count: 1, analyticsContext: captureAnalyticsContext(), invoke: { [weak self] in
                self?.sendMedia([MediaSenderContainer(path: path, isFile: true)])
            })
        }
    }
}

extension ChatInteraction: PollChatInteraction {
    public func sendPoll(_ media: EngineRawMedia, caption: ChatTextInputState, sent: @escaping () -> Void) { sendPaidMedias([media], caption, sent: sent) }
    public func appendPollOption(_ messageId: EngineMessage.Id, _ option: TelegramMediaPollOption, answered: @escaping (Bool) -> Void) { addPollOption(messageId, option, answered) }
}

extension ChatInteraction: LocationChatInteraction {
    public func sendPickedLocation(_ coordinate: PlatformCoordinate, _ venue: MapVenue?) { sendLocation(coordinate, venue) }

    public func confirmLocationSend(analyticsContext: AnalyticsContext, _ invoke: @escaping () -> Void) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        origin.withPresentation {
            confirmChatPaidMessages(self, count: 1, analyticsContext: origin, invoke: { [weak self] in
                self?.withScheduleDate { schedule in
                    self?.locationSchedule = schedule
                    invoke()
                }
            })
        }
    }
}

public protocol ChatSession: ChatPane {
    var chatInteraction: ChatInteraction { get }
}

public func chatSession(_ page: LoomScreenHost?) -> (any ChatSession)? { (page as? LoomScreenController)?.pageSession as? any ChatSession }
