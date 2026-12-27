import ColorPalette
import LoomUI
import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import Postbox
import InputDataUI
import SwiftSignalKit
import Foundation; import LoomCore; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

public struct ChatHistoryRowActions {
    public var isSelectable: Bool
    public var sending: Bool
    public var isFailed: Bool
    public var resendFailed: (MessageId) -> Void
    public var reply: () -> Bool
    public var edit: () -> Bool
    public var forward: () -> Bool
    public var react: () -> Bool
    public var menuItems: (_ rowWidth: CGFloat, _ local: CGPoint) -> Signal<[ContextMenuItem], NoError>
    public var menuAdditionView: () -> Signal<PlatformWindow?, NoError>
    public var menuSideView: () -> Signal<PlatformWindow?, NoError>
    public var menuPresentation: ColorPalette

    public init(isSelectable: Bool, sending: Bool, isFailed: Bool, resendFailed: @escaping (MessageId) -> Void, reply: @escaping () -> Bool, edit: @escaping () -> Bool, forward: @escaping () -> Bool, react: @escaping () -> Bool, menuItems: @escaping (_ rowWidth: CGFloat, _ local: CGPoint) -> Signal<[ContextMenuItem], NoError>, menuAdditionView: @escaping () -> Signal<PlatformWindow?, NoError>, menuSideView: @escaping () -> Signal<PlatformWindow?, NoError>, menuPresentation: ColorPalette) {
        self.isSelectable = isSelectable
        self.sending = sending
        self.isFailed = isFailed
        self.resendFailed = resendFailed
        self.reply = reply
        self.edit = edit
        self.forward = forward
        self.react = react
        self.menuItems = menuItems
        self.menuAdditionView = menuAdditionView
        self.menuSideView = menuSideView
        self.menuPresentation = menuPresentation
    }

    public func selectMessage(in row: ChatHistoryMessageRow, selected: Bool? = nil) {
        guard isSelectable, let message = row.message else { return }
        row.chatInteraction.withToggledSelectedMessage { current in
            if let selected, selected == current.isSelectedMessageId(message.id) { return current }
            return current.withToggledSelectedMessage(message.id)
        }
    }
}
