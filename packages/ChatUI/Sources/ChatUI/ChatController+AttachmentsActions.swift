import PlatformServices
import Foundation
import Postbox
import SwiftSignalKit
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramMedia
import AppAnalytics

extension ChatController {
    func installAttachmentsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.attachFile = { [weak self] asMedia in
            self?.openAttachmentFiles(asMedia: asMedia)
        }
        chatInteraction.attachPhotoOrVideo = { [weak self] type in
            switch type {
            case .photo:
                self?.openAttachmentFiles(asMedia: true, mediaPicker: .photos, exts: FeatureFilePanelsHooks.photoExts)
            case .video:
                self?.openAttachmentFiles(asMedia: true, mediaPicker: .videos, exts: MediaFileKinds.filmExtensions)
            case nil:
                self?.openAttachmentFiles(asMedia: true, mediaPicker: .photosAndVideos)
            }
        }

        chatInteraction.attachPicture = { [weak self] in
            let analyticsContext = self?.chatInteraction.captureAnalyticsContext()
            guard let `self` = self else {return}
            if let window = self.window {
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .imagePicker, mode: .media, source: self.analyticsScreen)
                guard self.chatInteraction.presentation.canAttach(.photos) else {
                    journey?.fail(.permission)
                    if let text = self.chatInteraction.presentation.attachRestrictionText(.photos) {
                        LoomAppUI.toast(text, for: window)
                    }
                    return
                }
                let selectionAction = self.chatInteraction.captureDeferredSendAction()
                FeatureFilePanelsHooks.pickImage(for: window, analyticsContext: analyticsContext, completion: { [weak self] picture in
                    guard let self else {
                        journey?.discard()
                        return
                    }
                    guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                    if let picture {
                        journey?.preparing()
                        let preparedAction = self.chatInteraction.captureDeferredSendAction()
                        let file = switch picture {
                        case let .image(image): putToTemp(image: image)
                        case let .photo(data): putToTemp(imageData: data)
                        }
                        let signal = file |> deliverOnMainQueue
                        _ = (analyticsContext ?? Analytics.shared.unresolvedContext()).preservingPresentation(signal).start(next: { [weak self] path in
                            guard let self else {
                                journey?.discard()
                                return
                            }
                            guard preparedAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                            self.chatInteraction.showPreviewSender([URL(fileURLWithPath: path)], true, nil, analyticsContext: analyticsContext, journey: journey)
                        })
                    } else {
                        journey?.discard()
                    }
                })
            }
        }

        chatInteraction.attachLocation = { [weak self] morphRegion in
            guard let `self` = self else {return}
            self.chatInteraction.showLocationPicker(morphRegion: morphRegion)
        }

        chatInteraction.attachAudio = { [weak self] morphRegion in
            guard let `self` = self else { return }
            guard self.chatInteraction.presentation.canAttach(.music) else {
                if let text = self.chatInteraction.presentation.attachRestrictionText(.music) {
                    LoomAppUI.toast(text, for: context.window)
                }
                return
            }
            LoomScreens.present(LoomScreens.modal("peermedia.sendaudio", context: context, native: ["chatInteraction": self.chatInteraction]), for: context.window, morphRegion: morphRegion)
        }
    }

    private func openAttachmentFiles(asMedia: Bool, mediaPicker: ChatAttachmentPicker? = nil, exts: [String]? = nil) {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        guard let window else { return }
        let context = self.context
        let journey = chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: mediaPicker == nil ? .attachFile : .attachPhotoVideo, mode: asMedia ? .media : .file, source: analyticsScreen)
        let selectionAction = chatInteraction.captureDeferredSendAction()
        if let slowMode = chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
            journey?.fail(.slowMode)
            genericView.inputView.showAttachmentTooltip(errorText)
            if let last = slowMode.sendingIds.last {
                chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
            }
            return
        }
        guard mediaPicker != nil || chatInteraction.peer != nil else { return }
        let picker = mediaPicker ?? (asMedia ? .media : .files)
        guard chatInteraction.presentation.canAttach(picker) else {
            journey?.fail(.permission)
            if let text = chatInteraction.presentation.attachRestrictionText(picker) {
                LoomAppUI.toast(text, for: window)
            }
            return
        }

        FeatureFilePanelsHooks.filePanel(with: exts, allowMultiple: true, canChooseDirectories: true, for: window, analyticsContext: analyticsContext, cancelled: {
            guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
            journey?.cancel()
        }, completion: { [weak self] result in
            guard let self else {
                journey?.discard()
                return
            }
            guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
            guard let result else {
                journey?.discard()
                return
            }
            guard !result.isEmpty else {
                journey?.fail(.emptySelection)
                return
            }
            var rejectedForSize = false
            let paths = result.filter { path in
                guard let size = fileSize(path) else { return false }
                let accepted = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                rejectedForSize = rejectedForSize || !accepted
                return accepted
            }
            let blocker: AnalyticsMediaJourney.Spec.LastBlocker = rejectedForSize ? .sizeLimit : .fileUnavailable
            if paths.isEmpty {
                journey?.fail(blocker)
                AppActions.perform(.featureShowFileLimit, context, nil)
                return
            }
            if paths.count < result.count {
                journey?.blocked(blocker)
            }
            self.chatInteraction.showPreviewSender(paths.map { URL(fileURLWithPath: $0) }, asMedia, nil, analyticsContext: analyticsContext, journey: journey)
        })
    }
}
