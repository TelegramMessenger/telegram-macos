import Foundation
import LoomCore
import ChatCore
import InputView
import LoomUI
import Postbox
import SwiftSignalKit
import PlatformServices
import TelegramContext
import TelegramCore

public struct ChatHeaderPopupPlacement {
    public let viewport: () -> NSRect
    public let mount: (LoomSplitSlot) -> Void

    public init(viewport: @escaping () -> NSRect, mount: @escaping (LoomSplitSlot) -> Void) {
        self.viewport = viewport
        self.mount = mount
    }
}

public protocol ChatSearchInputContextHelper: AnyObject {
    func present(result: ChatPresentationInputQueryResult?, in document: ChatHeaderDocumentView, anchor: String, selectIndex: Int?, animated: Bool)
    func updateLayout(_ transition: ContainedViewLayoutTransition)
    func dismiss()
}

private final class PlaceholderSearchInputContextHelper: ChatSearchInputContextHelper {
    func present(result: ChatPresentationInputQueryResult?, in document: ChatHeaderDocumentView, anchor: String, selectIndex: Int?, animated: Bool) {}
    func updateLayout(_ transition: ContainedViewLayoutTransition) {}
    func dismiss() {}
}

public struct ChatHeaderPanelsHooks {
    public static var bindTransfers: (any AccountContextProtocol, @escaping (String) -> MediaResource?, @escaping (String, Bool) -> Void) -> (key: String, close: () -> Void) = { _, _, _ in ("", {}) }
    public var chatMenuItems: (Message, ChatInteraction) -> Signal<[ContextMenuItem], NoError>
    public var emojiImage: (TelegramMediaFile, Account, NSSize, CGFloat, PlatformColor) -> Signal<LoomPixelImage?, NoError>
    public var fieldMotionDuration: Double
    public var scrambleSymbols: [String]
    public var makeSearchInputContextHelper: (ChatInteraction) -> any ChatSearchInputContextHelper
    public var makeAccessoryEmoji: (TextInputTextCustomEmojiAttribute, CGSize, PlatformColor, any AccountContextProtocol) -> LoomInlineMedia?

    public init(
        chatMenuItems: @escaping (Message, ChatInteraction) -> Signal<[ContextMenuItem], NoError> = { _, _ in .single([]) },
        emojiImage: @escaping (TelegramMediaFile, Account, NSSize, CGFloat, PlatformColor) -> Signal<LoomPixelImage?, NoError> = { _, _, _, _, _ in .single(nil) },
        fieldMotionDuration: Double = 0.22,
        scrambleSymbols: [String] = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"],
        makeSearchInputContextHelper: @escaping (ChatInteraction) -> any ChatSearchInputContextHelper = { _ in ChatHeaderPanelsHooks.placeholderSearchInputContextHelper() },
        makeAccessoryEmoji: @escaping (TextInputTextCustomEmojiAttribute, CGSize, PlatformColor, any AccountContextProtocol) -> LoomInlineMedia? = { _, _, _, _ in nil }
    ) {
        self.chatMenuItems = chatMenuItems
        self.emojiImage = emojiImage
        self.fieldMotionDuration = fieldMotionDuration
        self.scrambleSymbols = scrambleSymbols
        self.makeSearchInputContextHelper = makeSearchInputContextHelper
        self.makeAccessoryEmoji = makeAccessoryEmoji
    }

    public static func placeholderSearchInputContextHelper() -> any ChatSearchInputContextHelper {
        PlaceholderSearchInputContextHelper()
    }

    public static var shared = ChatHeaderPanelsHooks()
}
