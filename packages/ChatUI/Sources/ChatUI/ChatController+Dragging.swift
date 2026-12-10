import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import FilePanelHooks
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramMediaUtils
import AppAnalytics

extension ChatController {
    func chatDraggingItems(for pasteboard: NSPasteboard) -> [DragItem] {
        
        if let window = self.window, hasModals(window) {
            return []
        }
        
        if case .block = chatInteraction.presentation.state {
            return []
        }

        let analyticsContext = self.chatInteraction.captureAnalyticsContext()
        let peerId = self.chatInteraction.peerId
        let dropAction = self.chatInteraction.captureDeferredSendAction()
        
        if let types = pasteboard.types, types.contains(.kFilenames) {
            let list = pasteboard.propertyList(forType: .kFilenames) as? [String]
            
            if let list = list, list.count > 0 {
                
                var items:[DragItem] = []
                
                var selectionBlocker: AnalyticsMediaJourney.Spec.LastBlocker?
                let list = list.filter { path -> Bool in
                    if let size = fileSize(path) {
                        let exceed = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                        if !exceed { selectionBlocker = .sizeLimit }
                        return exceed
                    }
                    if selectionBlocker == nil { selectionBlocker = .fileUnavailable }
                    return false
                }
                
                if list.count == 1, let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
                    let editingSessionId = self.editingSessionId
                    let messageId = editState.message.id
                    return [DragItem(title: L.chat.dropEditTitle, desc: L.chat.dropEditDesc, handler: { [weak self] in
                        guard let self, self.editingSessionId == editingSessionId,
                              self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId,
                              dropAction.takeIfCurrent() else { return }
                        let replacement = self.chatInteraction.beginMediaReplacement(entry: .dropTarget, mode: .media, context: analyticsContext)
                        NSApp.activate(ignoringOtherApps: true)
                        self.editCurrentMessagePhotoDisposable.set(nil)
                        self.updateMediaDisposable.set(analyticsContext.preservingPresentation(Sender.generateMedia(for: MediaSenderContainer(path: list[0], isFile: false), account: self.chatInteraction.interactionContext.account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat) |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                            guard let self, self.editingSessionId == editingSessionId,
                                  self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                            self.chatInteraction.applyMediaReplacement(media, request: replacement)
                        }))
                    })]
                }

                if !list.isEmpty {
                    
                    
                    let asMediaItem = DragItem(title: L.chat.dropTitle, desc: L.chat.dropQuickDesc, handler:{ [weak self] in
                        guard let self, dropAction.takeIfCurrent() else { return }
                        NSApp.activate(ignoringOtherApps: true)
                        let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .media, via: .dragDrop, source: self.analyticsScreen)
                        if let selectionBlocker { journey?.blocked(selectionBlocker) }
                        self.chatInteraction.showPreviewSender(list.map { URL(fileURLWithPath: $0) }, true, nil, analyticsContext: analyticsContext, journey: journey)
                    })
                    let fileTitle: String
                    let fileDesc: String
                    
                    if list.count == 1, list[0].isDirectory {
                        fileTitle = L.chat.dropFolderTitle
                        fileDesc = L.chat.dropFolderDesc
                    } else {
                        fileTitle = L.chat.dropTitle
                        fileDesc = L.chat.dropAsFilesDesc
                    }
                    let asFileItem = DragItem(title: fileTitle, desc: fileDesc, handler: { [weak self] in
                        guard let self, dropAction.takeIfCurrent() else { return }
                        NSApp.activate(ignoringOtherApps: true)
                        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
                        if shift, self.mode.customChatContents?.acceptsStagedFiles != true {
                            let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .file, via: .dragDrop, source: self.analyticsScreen)
                            if let selectionBlocker { journey?.blocked(selectionBlocker) }
                            journey?.selected(count: list.count, mode: .file)
                            confirmChatPaidMessages(self.chatInteraction, count: list.count, analyticsContext: analyticsContext, invoke: { [weak self] in
                                self?.chatInteraction.sendMediaObserved(list.map { MediaSenderContainer(path: $0, caption: "", isFile: true) }, journey: journey, analyticsContext: analyticsContext)
                            }, cancelled: {
                                journey?.discard()
                            })
                        } else {
                            let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .file, via: .dragDrop, source: self.analyticsScreen)
                            if let selectionBlocker { journey?.blocked(selectionBlocker) }
                            self.chatInteraction.showPreviewSender(list.map { URL(fileURLWithPath: $0) }, false, nil, analyticsContext: analyticsContext, journey: journey)
                        }
                    })
                    
                    items.append(asFileItem)
                    
                    
                    var asMedia:Bool = false
                    for path in list {
                        if FeatureFilePanelsHooks.mediaExts.contains(path.nsstring.pathExtension.lowercased()) {
                            asMedia = true
                            break
                        }
                    }
                    
                    if asMedia {
                        items.append(asMediaItem)
                    } 
    
                }

                return items
            }
            //NSTIFFPboardType
        } else if let types = pasteboard.types, types.contains(.tiff) {
            let data = pasteboard.data(forType: .tiff)
            if let data = data {
                
                if let editState = chatInteraction.presentation.interfaceState.editState, editState.canEditMedia {
                    let editingSessionId = self.editingSessionId
                    let messageId = editState.message.id
                    return [DragItem(title: L.chat.dropEditTitle, desc: L.chat.dropEditDesc, handler: { [weak self] in
                        guard let self, self.editingSessionId == editingSessionId,
                              self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId,
                              dropAction.takeIfCurrent() else { return }
                        let replacement = self.chatInteraction.beginMediaReplacement(entry: .dropTarget, mode: .media, context: analyticsContext)
                        NSApp.activate(ignoringOtherApps: true)
                        self.editCurrentMessagePhotoDisposable.set(nil)
                        let account = self.chatInteraction.interactionContext.account
                        self.updateMediaDisposable.set(analyticsContext.preservingPresentation(putToTemp(imageData: data) |> mapToSignal {
                            Sender.generateMedia(for: MediaSenderContainer(path: $0, isFile: false), account: account, isSecretRelated: peerId.namespace == Namespaces.Peer.SecretChat)
                        } |> deliverOnMainQueue).start(next: { [weak self] media, _ in
                            guard let self, self.editingSessionId == editingSessionId,
                                  self.chatInteraction.presentation.interfaceState.editState?.message.id == messageId else { return }
                            self.chatInteraction.applyMediaReplacement(media, request: replacement)
                        }))
                    })]
                }

                var items:[DragItem] = []

                let asMediaItem = DragItem(title: L.chat.dropTitle, desc: L.chat.dropQuickDesc, handler:{ [weak self] in
                    guard let self, dropAction.takeIfCurrent() else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .media, via: .dragDrop, source: self.analyticsScreen)
                    journey?.preparing()
                    let preparedAction = self.chatInteraction.captureDeferredSendAction()
                    _ = analyticsContext.preservingPresentation(putToTemp(imageData: data) |> deliverOnMainQueue).start(next: { [weak self] path in
                        guard let self else {
                            journey?.discard()
                            return
                        }
                        guard preparedAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                        self.chatInteraction.showPreviewSender([URL(fileURLWithPath: path)], true, nil, analyticsContext: analyticsContext, journey: journey)
                    })

                })
                
                let asFileItem = DragItem(title: L.chat.dropTitle, desc: L.chat.dropAsFilesDesc, handler:{ [weak self] in
                    guard let self, dropAction.takeIfCurrent() else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .dropTarget, mode: .file, via: .dragDrop, source: self.analyticsScreen)
                    journey?.preparing()
                    let preparedAction = self.chatInteraction.captureDeferredSendAction()
                    _ = analyticsContext.preservingPresentation(putToTemp(imageData: data) |> deliverOnMainQueue).start(next: { [weak self] path in
                        guard let self else {
                            journey?.discard()
                            return
                        }
                        guard preparedAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                        self.chatInteraction.showPreviewSender([URL(fileURLWithPath: path)], false, nil, analyticsContext: analyticsContext, journey: journey)
                    })
                })
                
                items.append(asFileItem)
                items.append(asMediaItem)
                
                return items
            }
        }
        
        return []
    }
}
