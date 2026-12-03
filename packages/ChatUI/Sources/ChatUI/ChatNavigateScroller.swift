import Cocoa
import InputDataUI
import TGUIKit
import TelegramCore

import Postbox
import TelegramTheme
import Localization


public class ChatNavigationScroller: ImageButton {

    public enum Source {
        case mentions
        case failed
        case reactions
        case pollVotes
        case scroller
        case scrollerUp
        public func image(_ theme: TelegramPresentationTheme) -> CGImage {
            switch self {
            case .mentions:
                return theme.icons.chatMention
            case .failed:
                return theme.icons.chat_failed_scroller
            case .reactions:
                return theme.icons.chat_reactions_badge
            case .pollVotes:
                return theme.icons.chat_poll_votes_badge
            case .scroller:
                return theme.icons.chatScrollUp
            case .scrollerUp:
                return theme.icons.chatScrollDown
            }
        }
        public func active(_ theme: TelegramPresentationTheme) -> CGImage {
            switch self {
            case .mentions:
                return theme.icons.chatMentionActive
            case .failed:
                return theme.icons.chat_failed_scroller_active
            case .reactions:
                return theme.icons.chat_reactions_badge_active
            case .pollVotes:
                return theme.icons.chat_poll_votes_badge_active
            case .scroller:
                return theme.icons.chatScrollUpActive
            case .scrollerUp:
                return theme.icons.chatScrollDownActive
            }
        }
    }

    private var chatTheme: TelegramPresentationTheme?
    private var resolvedTheme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }
    private let source: Source
    private var count: Int32 = 0
    public init(_ source: Source) {
        self.source = source
        super.init()
        autohighlight = false
        imageView.isHidden = true
        self.setFrameSize(64,64)

        self.layer?.masksToBounds = false
        
        setGlassEffect(size: NSMakeSize(40, 40))
    }

    private var loom: ChatNavigateLoomContent?

    public func attachLoom(environment: LoomUIEnvironment) {
        guard let content = ChatNavigateLoomContent(environment: environment, frame: bounds, icon: source.image(resolvedTheme), active: source.active(resolvedTheme), pressed: controlState == .Highlight, count: count) else { return }
        loom?.screen.view.removeFromSuperview()
        loom = content
        addSubview(content.screen.view)
        needsLayout = true
    }

    private func syncLoom() {
        loom?.update(icon: source.image(resolvedTheme), active: source.active(resolvedTheme), pressed: controlState == .Highlight, count: count)
    }

    public override func stateDidUpdate(_ state: ControlState) {
        super.stateDidUpdate(state)
        syncLoom()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if let view = loom?.screen.view, hit === view || hit.isDescendant(of: view) {
            return isEventLess ? nil : self
        }
        return hit
    }

    public func updateCount(_ count: Int32) {
        self.count = count
        syncLoom()
    }

    public override func updateLocalizationAndTheme(theme presentation: PresentationTheme) {
        self.chatTheme = presentation as? TelegramPresentationTheme
        super.updateLocalizationAndTheme(theme: presentation)
        loom?.screen.presentationOverride = chatTheme === theme ? nil : chatTheme
        syncLoom()
    }

    public override func scrollWheel(with event: NSEvent) {

    }

    public override var accessibilityDefaultLabel: String? {
        switch source {
        case .mentions:
            return L.voiceOver.commonMentions
        case .failed:
            return L.voiceOver.chatFailed
        case .reactions:
            return L.voiceOver.commonUnreadReactions
        case .pollVotes:
            return L.voiceOver.chatPollVotes
        case .scroller:
            return L.voiceOver.commonScrollToBottom
        case .scrollerUp:
            return L.voiceOver.commonScrollUp
        }
    }

    public override func accessibilityValue() -> Any? {
        guard count > 0 else {
            return nil
        }
        switch source {
        case .scroller:
            return count == 1 ? L.voiceOver.chatUnreadMessagesOne(Int(count)) : L.voiceOver.chatUnreadMessages(Int(count))
        default:
            return Int(count).prettyNumber
        }
    }

    public var hasBadge: Bool {
        return count > 0
    }

    public override func layout() {
        super.layout()
        loom?.renderIfNeeded()
    }


    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }


}


