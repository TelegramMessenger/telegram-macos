import ChatUI
import Cocoa
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme

public struct PreviewSenderEmojiSelectedItem : Equatable {
    public enum Selection : Equatable {
        case normal
        case transparent
    }
    public enum Source : Equatable {
        case builtin(String)
        case custom(Int64)
    }
    public let source : Source
    public let type: Selection
    public init(source: Source, type: Selection) {
        self.source = source
        self.type = type
    }
}

public struct PreviewSenderEmojies {
    public let controller: ViewController
    public let update: (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, ChatInteraction) -> Void

    public init(controller: ViewController, update: @escaping (PeerId, @escaping (String, CGRect?) -> Void, @escaping (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, ChatInteraction) -> Void) {
        self.controller = controller
        self.update = update
    }
}

public extension AppAction where Input == TelegramPresentationTheme, Output == PreviewSenderEmojies? {
    static var previewSenderMakeEmojies: Self { .init("previewSender.makeEmojies") }
}

public extension AppAction where Input == (PeerId, [PreviewSenderEmojiSelectedItem], (StickerPackItem, NSRect?) -> Void, NSView & StickerFramesCollector), Output == Void {
    static var previewSenderShowMessageEffectsWindow: Self { .init("previewSender.showMessageEffectsWindow") }
}

public enum PreviewSenderLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("media.paidprice", bundle: .module) { context, arguments in
            let cancelled = arguments.native("cancelled", as: (() -> Void).self)
            return MediaPaidPriceLoomLibrary.make(context: context, cancelled: cancelled)
        }
    }
}
