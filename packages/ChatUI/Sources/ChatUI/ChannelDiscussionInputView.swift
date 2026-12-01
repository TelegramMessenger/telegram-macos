import Cocoa
import TGUIKit
import Postbox
import TelegramCore

import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel

public class ChannelDiscussionInputView: View {
    private let leftButton: TextButton = TextButton()
    private let rightButton: TextButton = TextButton()
    private var badge:BadgeNode?
    private var badgeView:View = View()
    private let disposable = MetaDisposable()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        leftButton.disableActions()
        rightButton.disableActions()
        addSubview(leftButton)
        addSubview(rightButton)
        addSubview(badgeView)
    }
    
    public func update(with chatInteraction: ChatInteraction, discussionGroupId: PeerId?, leftAction: String, rightAction: String) {
        leftButton.style = ControlStyle(font: .normal(.title),foregroundColor: theme.colors.accent)
        leftButton.set(text: leftAction, for: .Normal)
        leftButton.set(background: theme.colors.grayBackground, for: .Highlight)
        
        rightButton.style = ControlStyle(font: .normal(.title),foregroundColor: theme.colors.accent)
        rightButton.set(text: rightAction, for: .Normal)
        rightButton.set(background: theme.colors.grayBackground, for: .Highlight)
        
        
        leftButton.removeAllHandlers()
        leftButton.set(handler: { [weak chatInteraction] _ in
            chatInteraction?.toggleNotifications(nil)
        }, for: .Click)
        
        rightButton.removeAllHandlers()
        rightButton.set(handler: { [weak chatInteraction] _ in
            chatInteraction?.openDiscussion()
        }, for: .Click)
        
        let context = chatInteraction.interactionContext
        if let discussionGroupId = discussionGroupId {
            self.disposable.set((context.account.postbox.unreadMessageCountsView(items: [.peer(id: discussionGroupId, handleThreads: false)]) |> deliverOnMainQueue).start(next: { [weak self] unreadView in
                if let strongSelf = self {
                    let count = unreadView.count(for: .peer(id: discussionGroupId, handleThreads: false)) ?? 0
                    if count > 0 {
                        strongSelf.badge = BadgeNode(.initialize(string: Int(count).prettyNumber, color: theme.colors.underSelectedColor, font: .bold(.small)), theme.colors.accent)
                        strongSelf.badge!.view = strongSelf.badgeView
                        strongSelf.badgeView.setFrameSize(strongSelf.badge!.size)
                        strongSelf.addSubview(strongSelf.badgeView)
                    } else {
                        strongSelf.badgeView.removeFromSuperview()
                    }
                    strongSelf.needsLayout = true
                    
                }
            }))
        } else {
            self.badgeView.removeFromSuperview()
            self.disposable.set(nil)
        }
    }
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        leftButton.style = ControlStyle(font: .normal(.title),foregroundColor: theme.colors.accent)
        leftButton.set(background: theme.colors.grayBackground, for: .Highlight)
        rightButton.style = ControlStyle(font: .normal(.title),foregroundColor: theme.colors.accent)
        rightButton.set(background: theme.colors.grayBackground, for: .Highlight)
        
    }
    
    public override func layout() {
        super.layout()
        leftButton.frame = NSMakeRect(0, 0, frame.width / 2, frame.height)
        rightButton.frame = NSMakeRect(frame.width / 2, 0, frame.width / 2, frame.height)
        badgeView.centerY(x: rightButton.frame.maxX - (rightButton.frame.width - rightButton.textSize.width) / 2 + 5)

    }
    
    
    deinit {
        disposable.dispose()
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
