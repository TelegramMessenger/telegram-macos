import Cocoa
import TelegramCore
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import AlertsUI
import Localization

open class ChatScheduleController<Context: AccountContextProtocol>: ChatController<Context>, ChatScheduleControllerKind {
    open override var defaultBarTitle: String {
        return localizedString("Telegram.ChatScheduleController")
    }
    private let focusTarget: ChatFocusTarget?
    public override init(context: Context, chatLocation:ChatLocation, mode: ChatMode = .scheduled, focusTarget: ChatFocusTarget? = nil, initialAction:ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil) {
        self.focusTarget = focusTarget
        super.init(context: context, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder)
    }

    
    public override var removeAfterDisapper: Bool {
        return true
    }
    
    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

    }
    override func applyTransition(_ transition: ChatHistoryTransition, initialData: ChatHistoryCombinedInitialData, isLoading: Bool, processedView: ChatHistoryView, openingPosition: ChatHistoryOpeningPosition?) {
        
        let removedItems = self.genericView.historyItems.filter({ transition.deleted.contains($0.index) })
                
        super.applyTransition(transition, initialData: initialData, isLoading: isLoading, processedView: processedView, openingPosition: openingPosition)
        
        let currentItems = self.genericView.historyItems.filter({ $0 is ChatHistoryMessageRow })

        
        if !transition.inserted.isEmpty {
            let messages = transition.inserted.compactMap { ($1 as? ChatHistoryMessageRow)?.messages }.reduce([], { $0 + $1 })
            let message = messages.first(where: { $0.id == self.focusTarget?.messageId })
            if let message, message.pendingProcessingAttribute != nil {
                self.genericView.showVideoProccessingTooltip(context: context, source: .proccessing(message), animated: true)
            }
        } else if !removedItems.isEmpty {
            let messages = removedItems.compactMap { ($0 as? ChatHistoryMessageRow)?.messages }.reduce([], { $0 + $1 })
            
            let message = messages.first(where: { $0.id == self.focusTarget?.messageId })
            
            if let message, message.pendingProcessingAttribute != nil, currentItems.isEmpty {
                self.navigationController?.back()
                let controller = self.navigationController?.controller as? ChatController<Context>
                controller?.genericView.showVideoProccessingTooltip(context: context, source: .published(message), animated: true)
            } else if self.focusTarget == nil, let message = messages.first(where: { $0.pendingProcessingAttribute != nil }) {
                self.genericView.showVideoProccessingTooltip(context: context, source: .published(message), animated: true)
            }
            
        }
        
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        
        chatInteraction.sendPlainText = { _ in
            
        }
        let context = self.context
        
        chatInteraction.requestMessageActionCallback = { _, _, _ in
            alert(for: context.window, info: L.chat.scheduledInlineButtonError)
        }
        
        chatInteraction.vote = { _, _, _ in
            alert(for: context.window, info: L.chat.scheduledInlineButtonError)
        }
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        let controller = self.navigationController?.controller as? ChatController<Context>
        let current = self.chatInteraction.presentation.interfaceState
        
        let count = self.genericView.history.count
        
        controller?.chatInteraction.update(animated: false, { $0.withUpdatedHasScheduled(count > 1).updatedInterfaceState { _ in return current } })
        
    }
    
}
