import Colors
import ChatCore
import ChatModeTypes
import Foundation
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme

extension PeerInfoRowText {
    init(_ entities: [MessageTextEntity], _ text: String, _ context: any AccountContextProtocol, fontSize: CGFloat,
         openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, textColor: PlatformColor = theme.colors.text,
         linkColor: PlatformColor = theme.colors.link, underlineLinks: Bool = false) {
        let message = ChatMessageEntities.caption(text, entities: entities, context: context, fontSize: fontSize, textColor: textColor,
                                                  linkColor: linkColor, underlineLinks: underlineLinks, openInfo: openInfo)
        self.init(message.captionSpans(), message: message)
    }
}
