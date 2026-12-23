import Foundation; import LoomCore
import ChatModeTypes
import SwiftSignalKit
import TelegramCore
import TelegramContext

public enum ChatReferenceAvailability: Equatable {
    case available
    case loading
    case unavailable

    public static func resolve(hasContent: Bool, referencesPending: Bool) -> ChatReferenceAvailability {
        hasContent ? .available : referencesPending ? .loading : .unavailable
    }
}

public final class ChatLoadingReferenceModel: ChatAccessoryModel {
    public let story: Bool
    private let quote: EngineMessageReplyQuote?
    public let displaysQuote: Bool

    public init(context: any AccountContextProtocol, story: Bool, quote: EngineMessageReplyQuote? = nil, presentation: ChatAccessoryPresentation? = nil, usesHistoryText: Bool = false) {
        self.story = story
        self.quote = quote
        let quoteText = quote.map(messageReplyQuoteText)
        self.displaysQuote = quoteText.map { !$0.text.isEmpty } ?? false
        super.init(context: context, presentation: presentation, drawLine: true, usesHistoryText: usesHistoryText)
        let blank = ChatTextSpans(" ", color: .clear, font: .normal(13))
        if let quoteText, displaysQuote {
            setReplyText(header: blank, message: replyQuote(quoteText), messageLineLimit: 8)
        } else {
            setReplyText(header: blank, message: blank)
        }
        nodeReady.set(.single(true))
    }

    public override var mediaInset: CGFloat { story ? plate.mediaInset : 0 }
    public override var quoteIcon: LoomPixelImage? { quote == nil ? nil : presentation.quoteIcon }
}
