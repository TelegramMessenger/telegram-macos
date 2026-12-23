import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import Postbox
import ChatModeTypes
import ColorPalette
import TelegramTheme
import TelegramContext
import InlineStickerLayer

public struct ChatAccessoryPresentation {
    public fileprivate(set) var background: PlatformColor
    public let colors: PeerNameColors.Colors
    public let enabledText: PlatformColor
    public let disabledText: PlatformColor
    public let quoteIcon: LoomPixelImage
    public let pattern: Int64?
    public let giftEmojiFileId: Int64?
    public let app: TelegramPresentationTheme

    public init(background: PlatformColor, colors: PeerNameColors.Colors, enabledText: PlatformColor, disabledText: PlatformColor, quoteIcon: LoomPixelImage, pattern: Int64?, giftEmojiFileId: Int64?, app: TelegramPresentationTheme) {
        self.background = background
        self.colors = colors
        self.enabledText = enabledText
        self.disabledText = disabledText
        self.quoteIcon = quoteIcon
        self.pattern = pattern
        self.giftEmojiFileId = giftEmojiFileId
        self.app = app
    }
}

public struct ChatAccessoryHistoryText {
    public let constrainedWidth: CGFloat
    public let lineLimit: Int
    public let layout: TelegramTextLayout
}

private struct ChatAccessoryTextSource {
    let spans: ChatTextSpans
    let paragraph: ChatTextSpans.Paragraph
    let lineLimit: Int32
    let cutout: TextSystem.AttributedParagraphOptions.Cutouts?
    private(set) var measured: ChatAccessoryHistoryText?

    init(_ text: ChatTextSpans, lineLimit: Int32, cutout: TextSystem.AttributedParagraphOptions.Cutouts?) {
        self.init(spans: text, paragraph: text.paragraph, lineLimit: lineLimit, cutout: cutout)
    }

    init(spans: ChatTextSpans, paragraph: ChatTextSpans.Paragraph, lineLimit: Int32, cutout: TextSystem.AttributedParagraphOptions.Cutouts?) {
        self.spans = spans
        self.paragraph = paragraph
        self.lineLimit = lineLimit
        self.cutout = cutout
    }

    mutating func measure(width: CGFloat) -> CGSize {
        if let measured {
            let layout = measured.layout
            if width == measured.constrainedWidth { return layout.size }
            if width > 0, !layout.isTruncated, layout.quotes.isEmpty,
               cutout?.topTrailing == nil, cutout?.bottomTrailing == nil,
               layout.lines.count == 1, let line = layout.lines.first,
               !line.isRightToLeft, line.range.location == 0, line.range.length == layout.label.length,
               lineLimit == 1 ? width > max(cutout?.topLeading?.width ?? 0, layout.size.width) : width >= measured.constrainedWidth {
                return layout.size
            }
        }
        let effectiveWidth = width == 0 ? (measured?.constrainedWidth ?? 0) : width
        let layout = paragraph.layout(width: effectiveWidth, lineLimit: Int(lineLimit), cutouts: cutout ?? .init())
        measured = ChatAccessoryHistoryText(constrainedWidth: effectiveWidth, lineLimit: Int(lineLimit), layout: layout)
        return layout.size
    }
}

public struct ChatAccessoryPlate: Equatable {
    private static let evaluator = LoomDocumentEvaluator(id: "chat.history.accessory",
        document: try? LoomScreenSource.bundled(id: "chat.history.accessory", bundle: .module).bundledDocument(),
        trust: .app, memoizePureResults: 512)

    public static func plan(_ handler: String, _ facts: [Value]) -> LoomRecord {
        guard case let .record(value)? = evaluator.value(handler, facts, slot: "result") else { return LoomRecord() }
        return value
    }

    public let values: LoomRecord

    public init(metrics: Value = .null) {
        values = Self.plan("plate", [metrics])
    }

    public var leading: CGFloat { values["leading"]?.asFiniteDouble ?? 0 }
    public var trailing: CGFloat { values["trailing"]?.asFiniteDouble ?? 0 }
    public var vertical: CGFloat { values["vertical"]?.asFiniteDouble ?? 0 }
    public var minimumHeight: CGFloat { values["minimumHeight"]?.asFiniteDouble ?? 0 }
    public var mediaInset: CGFloat { values["mediaInset"]?.asFiniteDouble ?? 0 }
    var thumbnail: CGSize {
        let side = values["tile"]?.asFiniteDouble ?? 0
        return CGSize(width: side, height: side)
    }
    var radius: CGFloat { values["radius"]?.asFiniteDouble ?? 0 }
    var cutout: TextSystem.AttributedParagraphOptions.Cutouts { .init(topLeading: .init(width: mediaInset, height: values["cutoutHeight"]?.asFiniteDouble ?? 0)) }
}

open class ChatAccessoryModel: NSObject {
    public enum ModelType {
        case modern
        case classic
    }

    public let nodeReady = Promise<Bool>()
    public let context: any AccountContextProtocol
    public let drawLine: Bool
    public var plate = ChatAccessoryPlate() {
        didSet {
            if oldValue != plate, let source = message, source.cutout != nil {
                message = ChatAccessoryTextSource(spans: source.spans, paragraph: source.paragraph, lineLimit: source.lineLimit, cutout: cutout)
            }
        }
    }
    public private(set) var measuredInset: CGFloat = 0

    open var modelType: ModelType { .modern }
    open var quoteIcon: LoomPixelImage? { nil }
    open var updatedMedia: Media? { nil }
    open var cutout: TextSystem.AttributedParagraphOptions.Cutouts? { updatedMedia != nil ? plate.cutout : .init() }
    open var leftInset: CGFloat { plate.leading }
    open var mediaInset: CGFloat { 0 }

    open var isSideAccessory: Bool = false
    open var isSummarize: Bool = false
    open var size: NSSize = NSZeroSize
    open var width: CGFloat = 0
    open var sizeToFit: Bool = false
    public var topOffset: CGFloat { 0 }

    open var backgroundColor: PlatformColor {
        didSet { presentation.background = backgroundColor }
    }

    private var _presentation: ChatAccessoryPresentation?
    open var presentation: ChatAccessoryPresentation {
        set {
            _presentation = newValue
        }
        get {
            _presentation ?? ChatAccessoryPresentation(background: .clear, colors: .init(main: theme.colors.accent), enabledText: theme.colors.text, disabledText: theme.colors.grayText, quoteIcon: theme.icons[.message_quote_accent], pattern: nil, giftEmojiFileId: nil, app: theme)
        }
    }

    private var header: ChatAccessoryTextSource?
    private var message: ChatAccessoryTextSource?

    public private(set) var textRevision = 0
    public var headerSpans: ChatTextSpans? { header?.spans }
    public var messageSpans: ChatTextSpans? { message?.spans }
    public var measuredHistoryHeader: ChatAccessoryHistoryText? { header?.measured }
    public var measuredHistoryMessage: ChatAccessoryHistoryText? { message?.measured }

    public init(context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, drawLine: Bool = true, usesHistoryText _: Bool = false) {
        self.context = context
        self.drawLine = drawLine
        _presentation = presentation
        backgroundColor = theme.colors.background
        super.init()
    }

    public func setReplyText(header: ChatTextSpans?, message: ChatTextSpans, messageLineLimit: Int32 = 1, messageCutout: TextSystem.AttributedParagraphOptions.Cutouts? = nil) {
        textRevision &+= 1
        self.header = header.map { ChatAccessoryTextSource($0, lineLimit: 1, cutout: nil) }
        self.message = ChatAccessoryTextSource(message, lineLimit: messageLineLimit, cutout: messageCutout)
    }

    open func measureSize(_ width: CGFloat = 0, sizeToFit: Bool = false) {
        self.sizeToFit = sizeToFit
        let loading = self as? ChatLoadingReferenceModel
        let facts: Value = ["width": .double(width), "fit": .bool(sizeToFit), "quote": .bool(quoteIcon != nil),
                            "media": .double(mediaInset), "cutout": .bool(cutout != nil), "side": .bool(isSideAccessory),
                            "top": .double(topOffset), "loading": .bool(loading != nil), "story": .bool(loading?.story == true)]
        let widths = ChatAccessoryPlate.plan("widths", [.record(plate.values), facts])
        let title = header?.measure(width: widths["header"]?.asFiniteDouble ?? 0)
        let body = message?.measure(width: widths["message"]?.asFiniteDouble ?? 0)
        func extent(_ size: CGSize?) -> Value {
            size.map { .list([.double($0.width), .double($0.height)]) } ?? .null
        }
        let result = ChatAccessoryPlate.plan("size", [.record(plate.values), facts, .record(widths), extent(title), extent(body)])
        size = CGSize(width: result["w"]?.asFiniteDouble ?? 0, height: result["h"]?.asFiniteDouble ?? 0)
        measuredInset = result["inset"]?.asFiniteDouble ?? 0
        self.width = width
    }
}
