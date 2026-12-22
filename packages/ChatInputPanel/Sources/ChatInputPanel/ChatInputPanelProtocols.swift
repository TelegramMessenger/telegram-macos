import ChatCore
import LoomUI
import Cocoa
import enum LoomCore.Value
import InputView
import InputTextView
import Postbox
import RichTextEditorCore; import struct RichTextEditorCore.Document
import RichTextEditorViews
import SwiftSignalKit
import LoomAppKit
import PlatformServices
import TelegramCore
import TelegramTheme
import InputDataUI

public protocol ChatVoiceTranscriptionInteraction: ChatInteraction {
    func dictationChatLanguageSignal() -> Signal<String?, NoError>
    func prepareAudioFileTranscriptionClip(_ clip: Data, trimRange: Range<Double>?) -> Signal<(Data, Double), AudioFileTranscriptionError>
    func audioFileTranscriptionErrorDescription(_ error: AudioFileTranscriptionError) -> String
}

public protocol InputContextInteraction: ChatInteraction {
    func launchMediaSendFlight(_ view: LoomView, _ rect: CGRect, _ layer: CALayer, _ mediaId: MediaId)
}

public struct ChatInputSendAnchor {
    public let screen: ChatInputPartScreen
    public let rect: () -> NSRect?
    public let icon: CGImage
    public let setIconHidden: (Bool) -> Void
}

public protocol ChatInputActionChipsHost: AnyObject {
    var isShown: Bool { get }
    var groupedGlass: Bool { get set }
    var fitsWithoutScrolling: Bool { get }
    var actionChipsPartPrefix: String? { get }
    var actionChipsOverhangHeight: CGFloat { get }
    var actionChipsFadeDuration: Double { get }
    func actionChipsFrame(field: NSRect) -> NSRect
    func glassSlots() -> [(id: String, frame: NSRect, radius: CGFloat, tint: NSColor?)]
}

public protocol ChatInputRichDraftPreview: AnyObject {
    var screen: LoomEmbeddedScreen { get }
    var maxContentHeight: CGFloat { get set }
    var onSend: (() -> Void)? { get set }
    var onEditorHeightChange: (() -> Void)? { get set }
    var onEditorContentChange: (() -> Void)? { get set }
    var editorResponder: NSResponder? { get }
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
    case date(Int32)
    case url(String)

    public static func parse(_ link: String) -> ChatInputRichTextEditorLink {
        let mentionPrefix = "tg://user?id="
        if link.hasPrefix(mentionPrefix), let userId = Int64(link.dropFirst(mentionPrefix.count)), userId > 0, userId < (1 << 52) {
            return .mention(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(userId)))
        }
        let datePrefix = "tg://timestamp?t="
        if link.hasPrefix(datePrefix), let date = Int32(link.dropFirst(datePrefix.count)) { return .date(date) }
        return .url(link)
    }

    public func richText(_ text: RichText) -> RichText {
        switch self {
        case let .mention(peerId): return .textMentionName(text: text, peerId: peerId.id._internalGetInt64Value())
        case let .date(date): return .textDate(text: text, date: date, format: nil)
        case let .url(url): return .url(text: text, url: url, webpageId: nil)
        }
    }
}

public struct ChatInputPanelHooks {
    public static var renderBitmap: (PlatformBitmap) -> CGImage? = { _ in nil }
    public var contextQueryRange: (ChatTextInputState, Bool) -> Range<String.Index>? = { _, _ in nil }
    public var isSilentSendShortcut: (NSEvent) -> Bool = { _ in false }
    public var showWalletSendMoney: (ChatInteraction, TelegramUser, Bool, (() -> ModalMorphRegion?)?) -> Void = { _, _, _, _ in }
    public var showRichTextEditor: (ChatInteraction, ChatInputRichTextEditorSeed, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }
    public var makeRichDraftPreview: () -> (any ChatInputRichDraftPreview)? = { nil }
    public var makeDocumentPasteCoordinator: () -> (any ChatInputDocumentPasteCoordinator)? = { nil }
    public var processPasteboard: (PlatformPasteboard, ChatInteraction, Window) -> Bool = { _, _, _ in false }
    public var pasteboardRichText: (PlatformPasteboard) -> Signal<RichTextPaste, NoError>? = { _ in nil }
    public var launchVoiceSendFlight: (ChatInteraction, any ChatVoiceFlightOverlay) -> Bool = { _, _ in false }
    public var isRecordingNavigationHit: (Window, NSPoint) -> Bool = { _, _ in false }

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
