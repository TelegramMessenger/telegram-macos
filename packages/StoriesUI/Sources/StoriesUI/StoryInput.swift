import Foundation
import PlatformServices; import Colors
import Postbox
import TelegramCore
import ColorPalette
import FoundationUtils
import InputTextView
import TelegramTheme
import TelegramUtils

extension MessageReaction.Reaction {
    static var defaultStoryLike: MessageReaction.Reaction {
        return .builtin("❤️".withoutColorizer)
    }
}

enum StoryInputState : Equatable {
    case focus
    case none
}

enum StoryInputKind: String {
    case liveStream = "live"
    case bot
    case channel
    case reply
    case unavailable
    case premiumRequired = "premium"
    case mine
}

extension StoryInputBar {
    func applyStoryInput(_ arguments: StoryArguments?, groupId: PeerId?, textView: InputEditingSession) {
        let color = PlatformColor(rgb: 0xffffff)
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
        textView.inputTheme = .init(quote: .init(foreground: colors, icon: PlatformImage(TelegramThemeHooks.shared.image(.iconQuote)), collapse: PlatformImage(TelegramThemeHooks.shared.image(.iconQuoteCollapse)), expand: PlatformImage(TelegramThemeHooks.shared.image(.iconQuoteExpand))), indicatorColor: darkAppearance.inputTheme.indicatorColor, backgroundColor: darkAppearance.inputTheme.backgroundColor, selectingColor: darkAppearance.inputTheme.selectingColor, textColor: darkAppearance.inputTheme.textColor, accentColor: darkAppearance.inputTheme.accentColor, grayTextColor: darkAppearance.inputTheme.grayTextColor, fontSize: darkAppearance.inputTheme.fontSize)
        self.updateInputState(animated: true)
        
        if let input = arguments?.interaction.presentation.findInput(groupId) {
            textView.set(input)
        }
        if let arguments = arguments {
            self.updateState(arguments.interaction.presentation, animated: false)
        }
        view.layer?.masksToBounds = false
    }
}
