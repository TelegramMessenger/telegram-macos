import Cocoa
import ChatHistoryModel
import ColorPalette
import CoreText
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TGUIKit

struct ChatHistoryTextRowLayout {
    let backdrop: ChatLoomBubbleBackdrop
    let body: ChatLoomTextBubble.Text?
    let time: ChatLoomTextBubble.Text?
    let edit: ChatLoomTextBubble.Text?
    let state: ChatLoomTextBubble.Check?
    let read: ChatLoomTextBubble.Check?
    let stamp: CGRect
    let fillMode: String
    let extras: ChatLoomTextBubble.Extras
    let families: ChatLoomBubbleFamilies
    let chrome: ChatLoomDrawnRowChrome
    let isList: Bool
    let hidesBody: Bool
}

extension ChatLoomTextBubble {
}
