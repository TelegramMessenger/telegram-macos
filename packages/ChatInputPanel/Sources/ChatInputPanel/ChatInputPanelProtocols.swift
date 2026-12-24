import ChatCore
import LoomUI
import LoomCore
import InputView
import Foundation; import InputTextView
import Postbox
import RichTextEditorCore; import struct RichTextEditorCore.Document
import RichTextEditorViews
import SwiftSignalKit
import PlatformServices
import TelegramCore
import TelegramTheme
import InputDataUI

public protocol ChatVoiceTranscriptionInteraction: ChatInteraction {
    func dictationChatLanguageSignal() -> Signal<String?, NoError>
    func prepareAudioFileTranscriptionClip(_ clip: Data, trimRange: Range<Double>?) -> Signal<(Data, Double), AudioFileTranscriptionError>
}

public protocol InputContextInteraction: ChatInteraction {
    func launchMediaSendFlight(_ view: LoomView, _ element: Element, _ mediaId: MediaId)
}

public struct ChatInputSendAnchor {
    public let screen: ChatInputPartScreen
    public let rect: () -> NSRect?
    public let icon: LoomPixelImage
    public let setIconHidden: (Bool) -> Void
}

public protocol ChatInputRichDraftPreview: AnyObject {
    var screen: LoomEmbeddedScreen { get }
    var maxContentHeight: CGFloat { get set }
    var onSend: (() -> Void)? { get set }
    var onEditorHeightChange: (() -> Void)? { get set }
    var onEditorContentChange: (() -> Void)? { get set }
    var editorResponder: AnyObject? { get }
    var isInlineEditing: Bool { get }
    var richDraftVInset: CGFloat { get }
    func currentOutgoing() -> [RichTextOutgoingBlock]?
    func currentMedia() -> [String: Media]
    func reseedEditorOnNextUpdate()
    func undoInline()
    func redoInline()
    func relayout(width: CGFloat) -> CGFloat
    func update(instantPage: InstantPage, width: CGFloat, chatInteraction: ChatInteraction?, theme: TelegramPresentationTheme) -> CGFloat
}

public protocol ChatInputDocumentPasteCoordinator: AnyObject {
    func paste(_ signal: Signal<RichTextPaste, NoError>, interaction: ChatInteraction, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void)
    func dispose()
}

public enum ChatInputRichTextEditorSeed {
    case empty
    case refetching(MessageId)
    case seeding(Document)
}

public enum ChatInputRichTextEditorLink {
    case mention(PeerId)
    case date(Int32, MessageTextEntityType.DateTimeFormat?)
    case url(String)

    private static let datePrefix = "tg://timestamp?t=", formatPrefix = "&f="

    static func dateLink(_ date: Int32, _ format: MessageTextEntityType.DateTimeFormat?) -> String {
        datePrefix + "\(date)" + (format.map { formatPrefix + "\($0.rawValue)" } ?? "")
    }

    public static func parse(_ link: String) -> ChatInputRichTextEditorLink {
        let mentionPrefix = "tg://user?id="
        if link.hasPrefix(mentionPrefix), let userId = Int64(link.dropFirst(mentionPrefix.count)), userId > 0, userId < (1 << 52) {
            return .mention(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(userId)))
        }
        if link.hasPrefix(datePrefix) {
            let parts = link.dropFirst(datePrefix.count).components(separatedBy: formatPrefix)
            if parts.count == 1, let date = Int32(parts[0]) { return .date(date, nil) }
            if parts.count == 2, let date = Int32(parts[0]), let format = Int32(parts[1]) { return .date(date, .init(stored: format)) }
        }
        return .url(link)
    }

    public func richText(_ text: RichText) -> RichText {
        switch self {
        case let .mention(peerId): return .textMentionName(text: text, peerId: peerId.id._internalGetInt64Value())
        case let .date(date, format): return .textDate(text: text, date: date, format: format)
        case let .url(url): return .url(text: text, url: url, webpageId: nil)
        }
    }
}

public struct ChatInputPanelHooks {
    public var contextQueryRange: (ChatTextInputState, Bool) -> Range<String.Index>? = { _, _ in nil }
    public var showWalletSendMoney: (ChatInteraction, TelegramUser, Bool, (() -> ModalMorphRegion?)?) -> Void = { _, _, _, _ in }
    public var showRichTextEditor: (ChatInteraction, ChatInputRichTextEditorSeed, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }
    public var makeRichDraftPreview: () -> (any ChatInputRichDraftPreview)? = { nil }
    public var makeDocumentPasteCoordinator: () -> (any ChatInputDocumentPasteCoordinator)? = { nil }
    public var processPasteboard: (PlatformPasteboard, ChatInteraction, HandlerWindow) -> Bool = { _, _, _ in false }
    public var pasteboardRichText: (PlatformPasteboard) -> Signal<RichTextPaste, NoError>? = { _ in nil }
    public var launchVoiceSendFlight: (ChatInteraction, LoomView) -> Bool = { _, _ in false }
    public var makeWidgetCell: (TelegramMediaWidget, CGFloat?, @escaping () -> CGSize?, @escaping (CGFloat) -> Void) -> LoomHostedControl? = { _, _, _, _ in nil }
    public var isRecordingNavigationHit: (PlatformWindow, NSPoint) -> Bool = { _, _ in false }

    public init() {}
    public static var shared = ChatInputPanelHooks()
}

extension ChatInteraction {
    var voiceTranscription: ChatVoiceTranscription? {
        get { voiceTranscriptionStorage as? ChatVoiceTranscription }
        set { voiceTranscriptionStorage = newValue }
    }

    public func updateEffectiveInputState(_ state: ChatTextInputState) { update({ $0.withUpdatedEffectiveInputState(state) }) }

    public var isSecretChat: Bool { presentation.peer?.isSecretChat ?? true }
}

public enum MessageActionsRestriction {
    public static func text(for presentation: ChatPresentationInterfaceState) -> String {
        let plan = ChatInputRootPlanner.shared.resolve("selectionRestriction", [Value.string(presentation.selectionPeerKind)], document: nil, cache: false)
        return plan["text"]?.asString ?? ""
    }
}
