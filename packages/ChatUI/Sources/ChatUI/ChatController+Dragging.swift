import Foundation
import PlatformServices
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramMedia
import AppAnalytics

extension ChatController {
    func chatDropActions(files: [String], image: Bool) -> [String: (PlatformPasteboard) -> Void] {
        guard navigationController?.isMainStack == true, navigationController?.controller === page else { return [:] }
        if let window, LoomModals.has(in: window) { return [:] }
        if case .block = chatInteraction.presentation.state { return [:] }
        let analyticsContext = self.chatInteraction.captureAnalyticsContext()
        let peerId = self.chatInteraction.peerId
        let dropAction = self.chatInteraction.captureDeferredSendAction()

        func editMediaItem(_ messageId: MessageId, media: @escaping (ChatController, PlatformPasteboard) -> Signal<(Media, String), NoError>?) -> (PlatformPasteboard) -> Void {
            let editingSessionId = self.editingSessionId
            return { [weak self] board in
                guard let self, self.editingSessionId == editingSessionId,
                      self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId,
                      dropAction.takeIfCurrent(), let media = media(self, board) else { return }
                let replacement = self.chatInteraction.beginMediaReplacement(entry: .dropTarget, mode: .media, context: analyticsContext)
                Platform.current.application.activate(ignoringOtherApps: true)
                self.cancel(.editedPhoto)
                self.run(.editedMedia, analyticsContext.preservingPresentation(media |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                    guard let self, self.editingSessionId == editingSessionId,
                          self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                    self.chatInteraction.applyMediaReplacement(media, request: replacement)
                }))
            }
        }

        if !files.isEmpty {
            var selectionBlocker: AnalyticsMediaJourney.Spec.LastBlocker?
            let list = files.filter { path -> Bool in
                if let size = fileSize(path) {
                    let exceed = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                    if !exceed { selectionBlocker = .sizeLimit }
                    return exceed
                }
                if selectionBlocker == nil { selectionBlocker = .fileUnavailable }
                return false
            }

            if list.count == 1, let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
                return ["edit": editMediaItem(editState.message.id) { controller, _ in
                    Sender.generateMedia(for: MediaSenderContainer(path: list[0], isFile: false), account: controller.chatInteraction.interactionContext.account,
                                         isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat)
                }]
            }

            guard !list.isEmpty else { return [:] }
            let fileKind = list.count == 1 && list[0].isDirectory ? "folder" : "file"
            var actions: [String: (PlatformPasteboard) -> Void] = [:]
            if list.contains(where: { FeatureFilePanelsHooks.mediaExts.contains($0.nsstring.pathExtension.lowercased()) }) {
                actions["media"] = { [weak self] _ in
                    guard let self, dropAction.takeIfCurrent() else { return }
                    Platform.current.application.activate(ignoringOtherApps: true)
                    let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .media, via: .dragDrop, source: self.analyticsScreen)
                    if let selectionBlocker { journey?.blocked(selectionBlocker) }
                    guard self.acceptsDrop(ofAny: list.flatMap(possibleSendingRights), journey: journey) else { return }
                    self.chatInteraction.showPreviewSender(list.map { URL(fileURLWithPath: $0) }, true, nil, analyticsContext: analyticsContext, journey: journey)
                }
            }
            actions[fileKind] = { [weak self] _ in
                guard let self, dropAction.takeIfCurrent() else { return }
                Platform.current.application.activate(ignoringOtherApps: true)
                let shift = Platform.current.input.currentEvent?.modifiers.contains(.shift) ?? false
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .file, via: .dragDrop, source: self.analyticsScreen)
                if let selectionBlocker { journey?.blocked(selectionBlocker) }
                let containers = list.map { MediaSenderContainer(path: $0, caption: "", isFile: true) }
                guard containers.allSatisfy({ self.acceptsDrop(ofAny: [$0.sendingRight], journey: journey) }) else { return }
                if shift, self.mode.customChatContents?.acceptsStagedFiles != true {
                    journey?.selected(count: list.count, mode: .file)
                    confirmChatPaidMessages(self.chatInteraction, count: list.count, analyticsContext: analyticsContext, invoke: { [weak self] in
                        self?.chatInteraction.sendMediaObserved(containers, journey: journey, analyticsContext: analyticsContext)
                    }, cancelled: {
                        journey?.discard()
                    })
                } else {
                    self.chatInteraction.showPreviewSender(list.map { URL(fileURLWithPath: $0) }, false, nil, analyticsContext: analyticsContext, journey: journey)
                }
            }
            return actions
        }
        guard image else { return [:] }
        if let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
            return ["edit": editMediaItem(editState.message.id) { controller, board in
                guard let data = board.data(forType: .tiff) ?? board.data(forType: .png) else { return nil }
                let account = controller.chatInteraction.interactionContext.account
                return putToTemp(imageData: data) |> mapToSignal {
                    Sender.generateMedia(for: MediaSenderContainer(path: $0, isFile: false), account: account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat)
                }
            }]
        }

        func pasteItem(asMedia: Bool) -> (PlatformPasteboard) -> Void {
            { [weak self] board in
                guard let self, let data = board.data(forType: .tiff) ?? board.data(forType: .png), dropAction.takeIfCurrent() else { return }
                Platform.current.application.activate(ignoringOtherApps: true)
                let mode: AnalyticsMediaJourney.Spec.MediaMode = asMedia ? .media : .file
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: mode,
                                                                             via: .dragDrop, source: self.analyticsScreen)
                guard self.acceptsDrop(ofAny: asMedia ? [.banSendPhotos, .banSendFiles] : [.banSendFiles], journey: journey) else { return }
                journey?.preparing()
                let preparedAction = self.chatInteraction.captureDeferredSendAction()
                _ = analyticsContext.preservingPresentation(putToTemp(imageData: data) |> deliverOnMainQueue).start(next: { [weak self] path in
                    guard let self else {
                        journey?.discard()
                        return
                    }
                    guard preparedAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                    self.chatInteraction.showPreviewSender([URL(fileURLWithPath: path)], asMedia, nil,
                                                           analyticsContext: analyticsContext, journey: journey)
                })
            }
        }
        return ["file": pasteItem(asMedia: false), "media": pasteItem(asMedia: true)]
    }

    private func acceptsDrop(ofAny rights: [TelegramChatBannedRightsFlags], journey: AnalyticsMediaJourney?) -> Bool {
        guard let text = chatInteraction.presentation.restrictionText(ifAllBanned: rights) else { return true }
        journey?.fail(.permission)
        LoomAppUI.info(text, for: context.window)
        return false
    }
}
