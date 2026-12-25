import AppAnalytics
import Foundation
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import ChatHistoryModel

public protocol ChatInterfaceController: AnyObject {
    var navigationController: LoomNavigationHost? { get }
    var chatInteraction: ChatInteraction { get }
    var chatHistory: ChatLoomHistoryModel { get }
    func inheritAnalyticsContext(_ inherited: AnalyticsContext)
}

public extension AppAction where Input == (PeerId, Bool, GroupCallSummary), Output == Signal<GroupCallPanelData?, GetCurrentGroupCallError> {
    static var chatInterfaceMakeGroupCallPanelData: Self { .init("chatInterface.makeGroupCallPanelData") }
}

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var chatInterfaceNewsFeedEnabled: Self { .init("chatInterface.newsFeedEnabled") }
}
