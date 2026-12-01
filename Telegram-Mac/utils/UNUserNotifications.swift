import Foundation
import UserNotifications
import SwiftSignalKit
import TelegramCore
import Postbox
import TGUIKit
import ApiCredentials
import AppKit
import HiddenChats
import FocusFilterCore
import AIAssistantUI
import ChatUI



enum HiddenChatNotificationPresentation {
    case visible
    case redacted
    case suppressed

    static func current(for userInfo: [AnyHashable: Any]) -> Self {
        guard let peerId = UNUserNotifications.notificationPeerId(userInfo),
              let rawAccountId = userInfo["accountId"] as? Int64,
              let hidden = HiddenChatsContext.all().first(where: { $0.accountId == AccountRecordId(rawValue: rawAccountId) }) else {
            return .visible
        }
        let visibility = hidden.current
        guard visibility.allowsActivity(from: peerId) else { return .suppressed }
        return visibility.hiddenPeerIds.contains(peerId) ? .redacted : .visible
    }

    func prepare(_ notification: NSUserNotification) -> Bool {
        switch self {
        case .visible:
            return true
        case .redacted:
            notification.title = appName
            notification.subtitle = nil
            notification.informativeText = strings().notificationLockedPreview
            notification.contentImage = nil
            notification.hasReplyButton = false
            return true
        case .suppressed:
            return false
        }
    }

    @available(macOS 10.14, *)
    func allowsPresentation(of content: UNNotificationContent) -> Bool {
        switch self {
        case .visible:
            return true
        case .redacted:
            return content.title == appName && content.subtitle.isEmpty &&
                content.body == strings().notificationLockedPreview &&
                content.attachments.isEmpty && content.categoryIdentifier.isEmpty
        case .suppressed:
            return false
        }
    }
}

class UNUserNotifications : NSObject {
    
    enum AuthorizationStatus : Int {
        case notDetermined = 0
        case denied = 1
        case authorized = 2
        case provisional = 3
    }
    fileprivate let manager: SharedNotificationManager
    fileprivate let queue:Queue = Queue(name: "org.telegram.notifies")
    internal required init(manager: SharedNotificationManager, focusPolicySource: any FocusFilterPolicySource) {
        self.manager = manager
        super.init()
        
        registerCategories()
    }
    
    fileprivate var bindings: SharedNotificationBindings {
        return manager.bindings
    }
    
    
    func registerCategories() {
       
    }
    static var _current:UNUserNotifications?
    static func initialize(manager: SharedNotificationManager, focusPolicySource: any FocusFilterPolicySource) {
        if #available(macOS 10.14, *) {
            _current = UNUserNotificationsNew(manager: manager, focusPolicySource: focusPolicySource)
        } else {
            _current = UNUserNotificationsOld(manager: manager, focusPolicySource: focusPolicySource)
        }
    }
    static var current:UNUserNotifications? {
        return _current
    }
    
    static func recurrentAuthorizationStatus(_ context: AccountContext) -> Signal<AuthorizationStatus, NoError> {
        return context.window.keyWindowUpdater |> mapToSignal { _ in
            return (authorizationStatus |> then(.complete() |> suspendAwareDelay(1 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
        } |> distinctUntilChanged
    }
    
    static var authorizationStatus: Signal<AuthorizationStatus, NoError> {
        return Signal { subscriber in
            if #available(macOS 10.14, *) {
                UNUserNotificationCenter.current().getNotificationSettings { settings in
                    if let value = AuthorizationStatus(rawValue: settings.authorizationStatus.rawValue) {
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                    }
                }
            } else {
                subscriber.putNext(.authorized)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    fileprivate func activateNotification(userInfo:[AnyHashable : Any], replyText: String? = nil) {
        if manager.deferUntilPasscodeUnlock({ [weak self] in self?.activateNotification(userInfo: userInfo) }) {
            manager.find(nil)?.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        if let conversation = userInfo["ai.conversation"] as? Int, let accountId = userInfo["accountId"] as? Int64 {
            NSApp.activate(ignoringOtherApps: true)
            _ = AIAssistantChats.activateNotification(account: accountId, conversation: Int32(conversation))
            return
        }
        if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32, let accountId = userInfo["accountId"] as? Int64 {
            guard let account = manager.activeAccounts.accounts.first(where: { $0.0 == AccountRecordId(rawValue: accountId) })?.1 else {
                return
            }
            let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
            self.bindings.navigateToStory(account, peerId)
            return
        }
        if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply"), let accountId = userInfo["accountId"] as? Int64 {
            
            let accountId = AccountRecordId(rawValue: accountId)
            
            guard let account = manager.activeAccounts.accounts.first(where: {$0.0 == accountId})?.1 else {
                return
            }
            
            closeAllModals()
            
            if let text = replyText {
                let reply: (PeerId, MessageId?) -> Void = { peerId, replyToMessageId in
                    let enqueue: (String) -> Void = { text in
                        _ = enqueueMessages(account: account, peerId: peerId, messages: [EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: Int64(messageId.id), replyToMessageId: replyToMessageId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
                        ChatAgentHooks.shared.observe?(peerId, "", .messageSent(text: text))
                    }
                    if let rewrite = ChatAgentHooks.shared.transform?(peerId, .send, text) {
                        _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { enqueue($0) })
                    } else {
                        enqueue(text)
                    }
                }
                if let sourceMessageId = getNotificationMessageId(userInfo: userInfo, for: "source") {
                    var replyToMessageId:MessageId?
                    if sourceMessageId.peerId.namespace != Namespaces.Peer.CloudUser {
                        replyToMessageId = sourceMessageId
                    }
                    reply(sourceMessageId.peerId, replyToMessageId)
                } else {
                    var replyToMessageId:MessageId?
                    if messageId.peerId.namespace != Namespaces.Peer.CloudUser {
                        replyToMessageId = messageId
                    }
                    reply(messageId.peerId, replyToMessageId)
                }
            } else {
                let fromId = getNotificationMessageId(userInfo: userInfo, for: "source")
                let threadData: MessageHistoryThreadData?
                if let data = userInfo["thread_data"] as? Data {
                    threadData = CodableEntry(data: data).get(MessageHistoryThreadData.self)
                } else {
                    threadData = nil
                }
                let isThread = userInfo["is_thread"] as? Bool
                if let threadId = getNotificationMessageId(userInfo: userInfo, for: "thread"), isThread == true {
                    self.bindings.navigateToThread(account, threadId, fromId, threadData)
                } else {
                    self.bindings.navigateToChat(account, messageId.peerId)
                }
                
                manager.find(accountId)?.window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            manager.find(nil)?.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    
    func add(_ notification: NSUserNotification) -> Void {
        
    }
    
    func clearNotifies(_ peerId:PeerId, maxId:MessageId) {
        
    }


    func clearNotifies(by msgIds: [MessageId]) {
       
    }

    func clearNotifies(peerIds: Set<PeerId>) {

    }

    static func notificationPeerId(_ userInfo: [AnyHashable: Any]) -> PeerId? {
        if let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
            return messageId.peerId
        }
        if let id = userInfo["story.peer.id"] as? Int64, let namespace = userInfo["story.peer.namespace"] as? Int32 {
            return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
        }
        return nil
    }
    
    func authorize(completion:@escaping(UNUserNotifications)->Void) {
        
    }

}


final class UNUserNotificationsOld : UNUserNotifications, NSUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: NSUserNotificationCenter, didDeliver notification: NSUserNotification) {
        
        let window: Window?
        if let accountId = notification.userInfo?["accountId"] as? Int64 {
            let accountId = AccountRecordId(rawValue: accountId)
            window = manager.find(accountId)?.window
        } else {
            window = manager.find(nil)?.window
        }
        guard let window = window else {
            return
        }
        if manager.requestUserAttention && !window.isKeyWindow {
            NSApp.requestUserAttention(.informationalRequest)
        }
        if let soundName = notification.soundName {
            if soundName != "default" {
                appDelegate?.playSound(soundName)
                notification.soundName = nil
            }
        }
    }
    
    required init(manager: SharedNotificationManager, focusPolicySource: any FocusFilterPolicySource) {
        super.init(manager: manager, focusPolicySource: focusPolicySource)
        NSUserNotificationCenter.default.delegate = self
    }
    
    

    @objc func userNotificationCenter(_ center: NSUserNotificationCenter, didDismissAlert notification: NSUserNotification) {
        guard !manager._lockedValue.passcodeLock else {
            return
        }
        if let userInfo = notification.userInfo, let timestamp = userInfo["timestamp"] as? Int32, let _ = userInfo["accountId"] as? Int64, let messageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
            
            bindings.applyMaxReadIndexInteractively(MessageIndex(id: messageId, timestamp: timestamp))
        }
    }
    
    func userNotificationCenter(_ center: NSUserNotificationCenter, didActivate notification: NSUserNotification) {
        center.removeDeliveredNotification(notification)
    }
    override func authorize(completion:@escaping(UNUserNotifications)->Void) {
        completion(self)
    }
    
    override func clearNotifies(_ peerId:PeerId, maxId:MessageId) {
        queue.async {
            
           let deliveredNotifications = NSUserNotificationCenter.default.deliveredNotifications
                        
            for notification in deliveredNotifications {
                if let notificationMessageId = getNotificationMessageId(userInfo: notification.userInfo ?? [:], for: "reply") {
                                   
                    let timestamp = notification.userInfo?["timestamp"] as? Int32 ?? 0
                    
                    if notificationMessageId.peerId == peerId, notificationMessageId <= maxId {
                        NSUserNotificationCenter.default.removeDeliveredNotification(notification)
                    } else if timestamp == 0 || timestamp + 24 * 60 * 60 < Int32(Date().timeIntervalSince1970) {
                        NSUserNotificationCenter.default.removeDeliveredNotification(notification)
                    }
                }
            }
        }
    }


    override func clearNotifies(peerIds: Set<PeerId>) {
        guard !peerIds.isEmpty else {
            return
        }
        queue.async {
            for notification in NSUserNotificationCenter.default.deliveredNotifications {
                if let peerId = UNUserNotifications.notificationPeerId(notification.userInfo ?? [:]), peerIds.contains(peerId) {
                    NSUserNotificationCenter.default.removeDeliveredNotification(notification)
                }
            }
        }
    }

    override func clearNotifies(by msgIds: [MessageId]) {
        queue.async {
            let deliveredNotifications = NSUserNotificationCenter.default.deliveredNotifications
            
            for notification in deliveredNotifications {
                if let notificationMessageId = getNotificationMessageId(userInfo: notification.userInfo ?? [:], for: "reply") {
                    for msgId in msgIds {
                        if notificationMessageId == msgId {
                            NSUserNotificationCenter.default.removeDeliveredNotification(notification)
                        }
                    }
                }
            }
        }
    }
    
    override func add(_ notification: NSUserNotification) -> Void {
        NSUserNotificationCenter.default.deliver(notification)
    }
}
    
@available(macOS 10.14, *)
final class UNUserNotificationsNew : UNUserNotifications, UNUserNotificationCenterDelegate {
    
    private var soundSettings: UNNotificationSetting? = nil

    private func focusChatIdentifier(userInfo: [AnyHashable: Any]) -> FocusChatIdentifier? {
        guard let accountId = userInfo["accountId"] as? Int64,
              let peerId = UNUserNotifications.notificationPeerId(userInfo) else { return nil }
        return FocusChatIdentifier(accountId: accountId, peerId: peerId.toInt64())
    }

    private let focusResolver: FocusNotificationResolver

    required init(manager: SharedNotificationManager, focusPolicySource: any FocusFilterPolicySource) {
        self.focusResolver = FocusNotificationResolver(policySource: focusPolicySource, accounts: { manager.activeAccounts.accounts })
        super.init(manager: manager, focusPolicySource: focusPolicySource)
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        focusResolver.resolve(identifier: focusChatIdentifier(userInfo: content.userInfo)) { decision in
            let allowed = decision.allowsNotification && HiddenChatNotificationPresentation.current(for: content.userInfo).allowsPresentation(of: content)
            completionHandler(allowed ? [.alert, .sound] : [])
        }
    }
    
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
    
        switch response.actionIdentifier {
        case UNNotificationDismissActionIdentifier: // Notification was dismissed by user
            completionHandler()
        case UNNotificationDefaultActionIdentifier:
            activateNotification(userInfo: response.notification.request.content.userInfo)
            if manager.requestUserAttention {
                NSApp.requestUserAttention(.informationalRequest)
            }
            completionHandler()
         case UNNotification.replyCategory:
            if let textResponse = response as? UNTextInputNotificationResponse {
                let reply = textResponse.userText
                activateNotification(userInfo: response.notification.request.content.userInfo, replyText: reply)
                completionHandler()
            }
        default:
            completionHandler()
        }
    }
    
    override func registerCategories() {
        let replyAction = UNTextInputNotificationAction(identifier: "reply", title: strings().notificationReply, options: [], textInputButtonTitle: strings().notificationTitleReply, textInputPlaceholder: strings().notificationInputReply)
        
        
        let replyCategory = UNNotificationCategory(identifier: "reply", actions: [replyAction], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([replyCategory])
        
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            self?.soundSettings = settings.soundSetting
        }
    }
    override func add(_ notification: NSUserNotification) -> Void {
        let userInfo = notification.userInfo ?? [:]
        focusResolver.resolve(identifier: focusChatIdentifier(userInfo: userInfo)) { [weak self] decision in
            guard decision.allowsNotification, HiddenChatNotificationPresentation.current(for: userInfo).prepare(notification) else { return }
            self?.addNotification(notification, userInfo: userInfo, focusDecision: decision)
        }
    }

    private func addNotification(_ notification: NSUserNotification, userInfo: [AnyHashable: Any], focusDecision: ResolvedFocusNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title ?? ""
        content.body = notification.informativeText ?? ""
        content.subtitle = notification.subtitle ?? ""
        
        if notification.hasReplyButton {
            content.categoryIdentifier = UNNotification.replyCategory
        }
        
        if let image = notification.contentImage {
            if let attachment = UNNotificationAttachment.create(identifier: "image", image: image, options: nil) {
                content.attachments = [attachment]
            }
        }
        content.userInfo = userInfo
        if #available(macOS 13.0, *), let criteria = focusDecision.filterCriteria {
            content.filterCriteria = criteria
        }
        let soundSettings = self.soundSettings
        
        guard let containerUrl = ApiEnvironment.legacyContainerURL?.path else {
            return
        }
        
        if let soundName = notification.soundName {
            if soundName == "default" {
                content.sound = .default
            } else {
                if let soundSettings = soundSettings {
                    switch soundSettings {
                    case .enabled:
                        if soundName.hasPrefix(containerUrl) {
                            content.sound = nil
                            appDelegate?.playSound(soundName)
                        } else {
                            let name = soundName.nsstring.lastPathComponent.nsstring.deletingPathExtension
                            content.sound = .init(named: .init(name))
                        }
                    default:
                        break
                    }
                }
            }
        }
        
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notification.identifier ?? "", content: content, trigger: nil), withCompletionHandler: { error in
                        
           
        })
    }
    
    override func authorize(completion: @escaping (UNUserNotifications) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound], completionHandler: { [weak self] completed, error in
            if completed, let strongSelf = self {
                completion(strongSelf)
            }
        })
    }
    
    override func clearNotifies(_ peerId:PeerId, maxId:MessageId) {
        queue.async {
            let manager = UNUserNotificationCenter.current()
            manager.getDeliveredNotifications(completionHandler: { notifications in
                for notification in notifications {
                    let userInfo = notification.request.content.userInfo
                    if let notificationMessageId = getNotificationMessageId(userInfo: userInfo, for: "reply") {
                        let timestamp = userInfo["timestamp"] as? Int32 ?? 0
                        if notificationMessageId.peerId == peerId, notificationMessageId <= maxId {
                            manager.removeDeliveredNotifications(withIdentifiers: [notification.request.identifier])
                        } else if timestamp == 0 || timestamp + 24 * 60 * 60 < Int32(Date().timeIntervalSince1970) {
                            manager.removeDeliveredNotifications(withIdentifiers: [notification.request.identifier])
                        }
                    }
                }
            })
        }
    }


    override func clearNotifies(peerIds: Set<PeerId>) {
        guard !peerIds.isEmpty else {
            return
        }
        queue.async {
            let manager = UNUserNotificationCenter.current()
            manager.getDeliveredNotifications(completionHandler: { notifications in
                let identifiers = notifications.filter { notification in
                    return UNUserNotifications.notificationPeerId(notification.request.content.userInfo).map { peerIds.contains($0) } ?? false
                }.map { $0.request.identifier }
                if !identifiers.isEmpty {
                    manager.removeDeliveredNotifications(withIdentifiers: identifiers)
                }
            })
            manager.getPendingNotificationRequests(completionHandler: { requests in
                let identifiers = requests.filter { request in
                    return UNUserNotifications.notificationPeerId(request.content.userInfo).map { peerIds.contains($0) } ?? false
                }.map { $0.identifier }
                if !identifiers.isEmpty {
                    manager.removePendingNotificationRequests(withIdentifiers: identifiers)
                }
            })
        }
    }

    override func clearNotifies(by msgIds: [MessageId]) {
        queue.async {
             UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                var remove: Set<String> = Set()
                for notification in notifications {
                    if let notificationMessageId = getNotificationMessageId(userInfo: notification.request.content.userInfo, for: "reply") {
                        for msgId in msgIds {
                            if notificationMessageId == msgId {
                                remove.insert(notification.request.identifier)
                            }
                        }
                    }
                }
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Array(remove))
            })
        }
    }
}







@available(macOS 10.14, *)
private extension UNNotificationAttachment {

    static func create(identifier: String, image: NSImage, options: [NSObject : AnyObject]?) -> UNNotificationAttachment? {
        let fileManager = FileManager.default
        let tmpSubFolderName = ProcessInfo.processInfo.globallyUniqueString
        let tmpSubFolderURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(tmpSubFolderName, isDirectory: true)
        do {
            try fileManager.createDirectory(at: tmpSubFolderURL, withIntermediateDirectories: true, attributes: nil)
            let imageFileIdentifier = identifier+".jpeg"
            let fileURL = tmpSubFolderURL.appendingPathComponent(imageFileIdentifier)
            let imageData = image.tiffRepresentation(using: .jpeg, factor: 1)
            try imageData?.write(to: fileURL)
            let imageAttachment = try UNNotificationAttachment(identifier: imageFileIdentifier, url: fileURL, options: options)
            return imageAttachment
        } catch {
            print("error " + error.localizedDescription)
        }
        return nil
    }
}


@available(macOS 10.14, *)
private extension UNNotification {
    static let replyCategory: String = "reply"
}
