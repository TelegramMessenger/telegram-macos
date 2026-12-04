import Cocoa
import TGUIKit
import TGModernGrowingTextView
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import InputView
import TelegramMedia
import TelegramMediaResources
import FoundationUtils
import ChatUI
import InputTextView
import ShortPeerRow
import TelegramTheme
import TelegramUtils
import TelegramContext

extension MessageReaction.Reaction {
    static var defaultStoryLike: MessageReaction.Reaction {
        return .builtin("❤️".withoutColorizer)
    }
}

enum StoryInputState : Equatable {
    case focus
    case none
}

protocol StoryInput {
    func setArguments(_ arguments: StoryArguments?, groupId: PeerId?) -> Void
    func updateState(_ state: StoryInteraction.State, animated: Bool) -> Void
    func updateInputText(_ state: ChatTextInputState, prevState: ChatTextInputState, animated: Bool) -> Void
    func updateInputState(animated: Bool)
    func installInputStateUpdate(_ f: ((StoryInputState)->Void)?) -> Void
    func resetInputView()
    func updateInputContext(with result:ChatPresentationInputQueryResult?, context: InputContextHelper, animated:Bool)
    func like(_ like: StoryReactionAction, resetIfNeeded: Bool)

    func update(_ story: StoryContentItem, animated: Bool)
    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition)
    
    var isFirstResponder: Bool { get }
    var text: UITextView? { get }
    var input: NSTextView? { get }
    var reservesStageInset: CGFloat { get }
    var actionAnchor: NSView? { get }
}

extension StoryInput {
    var reservesStageInset: CGFloat { 110 }
    var actionAnchor: NSView? { nil }
}

enum StoryInputKind: Equatable {
    case liveStream
    case bot
    case channel
    case reply
    case unavailable
    case premiumRequired
    case mine

    static func resolve(isLiveStream: Bool, isBot: Bool, isChannel: Bool, isSupergroup: Bool, isService: Bool, premiumRequired: Bool, isPremium: Bool, isMine: Bool) -> StoryInputKind {
        if isLiveStream {
            return .liveStream
        }
        if isBot {
            return .bot
        }
        if isChannel {
            return isSupergroup ? .reply : .channel
        }
        if isService {
            return .unavailable
        }
        if premiumRequired && !isPremium {
            return .premiumRequired
        }
        if isMine {
            return .mine
        }
        return .reply
    }
}

enum StoryInputFactory {
    static func make(entry: StoryContentContextState.FocusedSlice, context: any AccountContextProtocol, width: CGFloat) -> NSView & StoryInput {
        let peer = entry.peer._asPeer()
        let kind = StoryInputKind.resolve(isLiveStream: entry.item.storyItem.isLiveStream, isBot: peer.isBot, isChannel: peer is TelegramChannel, isSupergroup: peer.isSupergroup, isService: entry.peer.isService, premiumRequired: entry.additionalPeerData.premiumRequired, isPremium: context.isPremium, isMine: entry.peer.id == context.peerId)
        let frame = NSMakeRect(0, 0, width, 50)
        switch kind {
        case .liveStream:
            return StoryInputBar(kind: .liveStream, frame: frame)
        case .bot:
            return StoryInputBar(kind: .bot, frame: frame)
        case .channel:
            return StoryInputBar(kind: .channel, frame: frame)
        case .unavailable:
            return StoryInputBar(kind: .unavailable, frame: frame)
        case .premiumRequired:
            return StoryInputBar(kind: .premiumRequired, frame: frame)
        case .mine:
            return StoryInputBar(kind: .mine, frame: frame)
        case .reply:
            return StoryInputBar(kind: .reply, frame: frame)
        }
    }
}

extension StoryInput where Self: NSView {
    func updateInputSize(size: NSSize, animated: Bool) {
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        guard let superview = superview, let window = self.window else {
            return
        }
        
        let wSize = NSMakeSize(window.frame.width - 100, superview.frame.height - 110)
        let aspect = StoryLayoutView.size.aspectFitted(wSize)

        transition.updateFrame(view: self, frame: CGRect(origin: CGPoint(x: floorToScreenPixels(backingScaleFactor,  (superview.frame.width - size.width) / 2), y: aspect.height + 10 - size.height + 30), size: size))
        self.updateLayout(size: size, transition: transition)
    }
    
    func applyStoryInput(_ arguments: StoryArguments?, groupId: PeerId?, textView: UITextView) {
        let color = NSColor(rgb: 0xffffff)
        var colors: PeerNameColors.Colors = .init(main: color)
        if let arguments = arguments, let nameColor = arguments.context.myPeer?.namePeerColor {
            let peerColors = arguments.context.peerNameColors.get(nameColor)
            if peerColors.secondary != nil && peerColors.tertiary != nil {
                colors = .init(main: color, secondary: color.withAlphaComponent(0.2), tertiary: color.withAlphaComponent(0.2))
            } else if peerColors.secondary != nil {
                colors = .init(main: color, secondary: color.withAlphaComponent(0.2), tertiary: nil)
            }
        }
        textView.context = arguments?.context
        textView.inputTheme = .init(quote: .init(foreground: colors, icon: TelegramThemeHooks.shared.image(.iconQuote), collapse: TelegramThemeHooks.shared.image(.iconQuoteCollapse), expand: TelegramThemeHooks.shared.image(.iconQuoteExpand)), indicatorColor: darkAppearance.inputTheme.indicatorColor, backgroundColor: darkAppearance.inputTheme.backgroundColor, selectingColor: darkAppearance.inputTheme.selectingColor, textColor: darkAppearance.inputTheme.textColor, accentColor: darkAppearance.inputTheme.accentColor, grayTextColor: darkAppearance.inputTheme.grayTextColor, fontSize: darkAppearance.inputTheme.fontSize)
        self.updateInputState(animated: true)
        
        if let input = arguments?.interaction.presentation.findInput(groupId) {
            textView.set(input)
        }
        if let arguments = arguments {
            self.updateState(arguments.interaction.presentation, animated: false)
        }
        self.layer?.masksToBounds = false
    }
}
