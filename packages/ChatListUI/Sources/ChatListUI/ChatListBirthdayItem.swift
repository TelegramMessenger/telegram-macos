import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import AvatarUI
import ChatUI
import InputDataUI
import PremiumStatusUI
import StarsUI
import LoomCore
import LoomUI

struct ChatListBirthdayCaptions {
    final class Layout {
        let title: ChatListPassiveTextLayout
        let info: ChatListPassiveTextLayout

        init(title: ChatListPassiveTextLayout, info: ChatListPassiveTextLayout) {
            self.title = title
            self.info = info
        }

        var height: CGFloat {
            24 + title.size.height + info.size.height
        }

        func registration(in registry: LoomHostText) -> Value {
            func register(_ layout: ChatListPassiveTextLayout, key: String) -> Value {
                let spans: Value
                if let host = layout.host {
                    spans = LoomHostText.spans(id: key, generation: registry.register(key, host.withFixedColors()), text: layout.text)
                } else {
                    registry.unregister(key)
                    spans = .list([.record(["text": .string(layout.text)])])
                }
                return .record(["spans": spans, "width": .double(layout.size.width), "height": .double(layout.size.height)])
            }

            return .record([
                "title": register(title, key: ChatListBirthdayCaptions.titleKey),
                "info": register(info, key: ChatListBirthdayCaptions.infoKey),
                "height": .double(height),
            ])
        }
    }

    static let titleKey = "chatListBirthdayTitle"
    static let infoKey = "chatListBirthdayInfo"

    let title: NSAttributedString
    let info: NSAttributedString
    let avatarCount: Int

    var textX: CGFloat {
        avatarCount == 0 ? 10 : CGFloat(50 + (avatarCount - 1) * 20)
    }

    func measure(width: CGFloat) -> Layout {
        let textWidth = avatarCount == 0 ? max(300, width) - 35 : width - CGFloat(70 + (avatarCount - 1) * 24)
        return Layout(title: ChatListPassiveTextLayout(title, width: textWidth, lineLimit: 1),
                      info: ChatListPassiveTextLayout(info, width: textWidth, lineLimit: 2))
    }
}

protocol ChatListBirthdayNotice: AnyObject {
    var birthdayCaptions: ChatListBirthdayCaptions { get }
    var birthdayLayout: ChatListBirthdayCaptions.Layout? { get }
}

public final class ChatListAddBirthdayItem: ChatListRow, ChatListBirthdayNotice {
    let birthdayCaptions: ChatListBirthdayCaptions
    private(set) var birthdayLayout: ChatListBirthdayCaptions.Layout?
    public let context: any AccountContextProtocol
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol) {
        self.context = context
        self.birthdayCaptions = ChatListBirthdayCaptions(
            title: .initialize(string: L.chatList.birthdayAddTitle, color: theme.colors.text, font: .medium(.text)),
            info: .initialize(string: L.chatList.birthdayAddInfo, color: theme.colors.grayText, font: .normal(.text)),
            avatarCount: 0
        )
        super.init(initialSize, stableId: stableId)
        _ = self.makeSize(initialSize.width)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        birthdayLayout = birthdayCaptions.measure(width: width)
        return true
    }
    
    public func invoke(_ date: Date) {
        AppActions.perform(.featureUpdateAccountBirthday, context, date)
        _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()
    }
    
    public func dismiss() {
        _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()
    }
    func pickDate(morphSource: (() -> NSView?)? = nil) {
        guard let controller = (AppActions.perform(.featureMakeCalendarController, context, (Date(), 1900, true, 330, { date in
            self.invoke(date)
        })) ?? nil) as? ModalViewController else {
            return
        }
        showModal(with: controller, for: context.window, morphSource: morphSource)
    }
    
    public override var height: CGFloat {
        return birthdayLayout?.height ?? 24
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(birthdayCaptions.title)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(birthdayCaptions.info)
    }
}

final class ChatListBirthdayMenuItem: ContextMenuItem {
    let peer: Peer
    let nameMarkSize: CGSize?

    init(peer: Peer, accountPeerId: PeerId, handler: @escaping () -> Void) {
        self.peer = peer
        self.nameMarkSize = peer.id == accountPeerId ? nil : PremiumStatusControl.controlSize(peer, false, left: false)
        super.init(peer.displayTitle, handler: handler)
    }

    required convenience init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public final class ChatListBirthdayItem: ChatListRow, ChatListBirthdayNotice {
    public let birthdays: [UIChatListBirthday]
    public let context: any AccountContextProtocol
    let birthdayCaptions: ChatListBirthdayCaptions
    private(set) var birthdayLayout: ChatListBirthdayCaptions.Layout?

    public init(_ initialSize: NSSize, stableId: AnyHashable, birthdays: [UIChatListBirthday], context: any AccountContextProtocol) {
        self.birthdays = birthdays
        self.context = context
        
        let titleAttr = NSMutableAttributedString()
        if birthdays.count == 1 {
            titleAttr.append(string: L.chatList.birthdaySingleTitle(birthdays[0].peer._asPeer().compactDisplayTitle), color: theme.colors.text, font: .medium(.text))
        } else {
            titleAttr.append(string: L.chatList.birthdayMultipleTitle(birthdays.count), color: theme.colors.text, font: .medium(.text))
        }
        titleAttr.detectBoldColorInString(with: .medium(.text), color: theme.colors.accent)
        
        self.birthdayCaptions = ChatListBirthdayCaptions(
            title: titleAttr,
            info: .initialize(string: L.chatList.birthdayInfoNew(birthdays.count), color: theme.colors.grayText, font: .normal(.text)),
            avatarCount: min(2, birthdays.count)
        )
        super.init(initialSize, stableId: stableId)

        _ = self.makeSize(initialSize.width)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        birthdayLayout = birthdayCaptions.measure(width: width)
        return true
    }
    
    func loomMenuItems() -> [ContextMenuItem] {
        let context = self.context
        let accountPeerId = context.peerId
        return birthdays.map { birthday in
            ChatListBirthdayMenuItem(peer: birthday.peer._asPeer(), accountPeerId: accountPeerId) { [weak self] in
                confirmLockdownChatNavigation(context: context, peerId: birthday.peer.id) { [weak self] in
                    if let controller = AppActions.perform(.chatListMakeChatAdditionController, context, .peer(birthday.peer.id)) {
                        self?.context.bindings.rootNavigation().push(controller)
                    }
                }
            }
        }
    }
    
    public func invoke(morphSource: (() -> NSView?)? = nil) {
        let context = self.context
        multigift(context: context, selected: self.birthdays.map { $0.peer.id }, morphSource: morphSource)
    }
    
    public func dismiss() {
        _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.todayBirthdays.id).startStandalone()
    }

    public override var height: CGFloat {
        return birthdayLayout?.height ?? 24
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(birthdayCaptions.title)
    }
    
    public override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(birthdayCaptions.info)
    }
}
