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
        if let window, LoomModals.hasDialog(in: window) { return [:] }
        if case .block = chatInteraction.presentation.state { return [:] }
        let analyticsContext = self.chatInteraction.captureAnalyticsContext()
        let dropAction = self.chatInteraction.captureDeferredSendAction()

        let editsMedia = chatInteraction.presentation.interfaceState.editState?.canEditMedia == true
        let urls = files.map { URL(fileURLWithPath: $0, isDirectory: false) }, rights = files.isEmpty ? [[.banSendPhotos, .banSendFiles]] : files.map(possibleSendingRights)

        func drop(asMedia: Bool) -> (PlatformPasteboard) -> Void {
            { [weak self] board in
                let data = files.isEmpty ? board.data(forType: .tiff) ?? board.data(forType: .png) : nil
                guard let self, data != nil || !files.isEmpty, dropAction.takeIfCurrent() else { return }
                Platform.current.application.activate(ignoringOtherApps: true)
                let sendsAtOnce = !asMedia && !files.isEmpty && Platform.current.input.currentEvent?.modifiers.contains(.shift) == true && self.mode.customChatContents?.acceptsStagedFiles != true
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: asMedia ? .media : .file, via: .dragDrop, source: self.analyticsScreen)
                guard asMedia ? self.acceptsDrop(ofAny: rights.flatMap { $0 }, journey: journey) : rights.allSatisfy({ self.acceptsDrop(ofAny: Array($0.suffix(1)), journey: journey) }) else { return }
                guard let data else {
                    return self.chatInteraction.showPreviewSender(urls, asMedia, nil, analyticsContext: analyticsContext, journey: journey, taken: { [weak self] picked in
                        guard sendsAtOnce, let self, picked.count == files.count else { return false }
                        let containers = picked.map { MediaSenderContainer(path: $0.path, caption: "", isFile: true) }
                        journey?.selected(count: containers.count, mode: .file)
                        confirmChatPaidMessages(self.chatInteraction, count: containers.count, analyticsContext: analyticsContext, invoke: { [weak self] in
                            self?.chatInteraction.sendMediaObserved(containers, journey: journey, analyticsContext: analyticsContext)
                        }, cancelled: {
                            journey?.discard()
                        })
                        return true
                    })
                }
                self.chatInteraction.showPreviewSender(of: putToTemp(imageData: data) |> map { [URL(fileURLWithPath: $0)] }, asMedia, analyticsContext: analyticsContext, journey: journey)
            }
        }

        guard image || !files.isEmpty else { return [:] }
        if editsMedia, files.count < 2 { return ["edit": drop(asMedia: true)] }
        var actions = [files.count == 1 && urls[0].pathExtension.isEmpty ? "folder" : "file": drop(asMedia: false)]
        if files.isEmpty || urls.contains(where: { FeatureFilePanelsHooks.mediaExts.contains($0.pathExtension.lowercased()) }) { actions["media"] = drop(asMedia: true) }
        return actions
    }

    private func acceptsDrop(ofAny rights: [TelegramChatBannedRightsFlags], journey: AnalyticsMediaJourney?) -> Bool {
        guard let text = chatInteraction.presentation.restrictionText(ifAllBanned: rights) else { return true }
        journey?.fail(.permission)
        LoomAppUI.info(text, for: context.window)
        return false
    }
}
