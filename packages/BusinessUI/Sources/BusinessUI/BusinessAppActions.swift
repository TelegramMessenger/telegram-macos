import ChatModeTypes
import Cocoa
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public enum BusinessChatCategory {
    case existingChats
    case newChats
    case contacts
    case nonContacts
}

public struct BusinessSelectChatsRequest {
    public let categories: [BusinessChatCategory]
    public let categoriesTopSeparator: String
    public let categoriesBottomSeparator: String
    public let selected: Set<PeerId>
    public let contacts: Set<PeerId>
    public let limit: Int
    public let limitReachedText: String
    public let excludePeerIds: Set<PeerId>
    public let callback: ([PeerId]) -> Signal<Never, NoError>

    public init(categories: [BusinessChatCategory],
                categoriesTopSeparator: String,
                categoriesBottomSeparator: String,
                selected: Set<PeerId>,
                contacts: Set<PeerId>,
                limit: Int,
                limitReachedText: String,
                excludePeerIds: Set<PeerId>,
                callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.categories = categories
        self.categoriesTopSeparator = categoriesTopSeparator
        self.categoriesBottomSeparator = categoriesBottomSeparator
        self.selected = selected
        self.contacts = contacts
        self.limit = limit
        self.limitReachedText = limitReachedText
        self.excludePeerIds = excludePeerIds
        self.callback = callback
    }
}

public protocol BusinessStickerPreviewView: NSView {
    func updateBusinessSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol)
}

public protocol BusinessStickerPicker: AnyObject {
    func showStickerPicker(for control: Control)
}

public extension AppAction where Input == NSRect, Output == BusinessStickerPreviewView {
    static var businessMakeStickerPreviewView: Self { .init("business.makeStickerPreviewView") }
}

public extension AppAction where Input == (TelegramMediaFile) -> Void, Output == BusinessStickerPicker {
    static var businessMakeStickerPicker: Self { .init("business.makeStickerPicker") }
}

public extension AppAction where Input == (ChatMode, ChatInitialAction?), Output == Void {
    static var businessOpenCustomChat: Self { .init("business.openCustomChat") }
}

public extension AppAction where Input == String, Output == Void {
    static var businessShareLink: Self { .init("business.shareLink") }
}

public extension AppAction where Input == BusinessSelectChatsRequest, Output == Void {
    static var businessSelectChats: Self { .init("business.selectChats") }
}
