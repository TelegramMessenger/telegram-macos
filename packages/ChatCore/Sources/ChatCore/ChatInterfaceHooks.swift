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

public extension AppAction {
    static var chatInterfaceMakeGroupCallPanelData: AppAction<(PeerId, Bool, GroupCallSummary), Signal<GroupCallPanelData?, GetCurrentGroupCallError>> { .init("chatInterface.makeGroupCallPanelData") }
    static var chatInterfaceNewsFeedEnabled: AppAction<Void, Signal<Bool, NoError>> { .init("chatInterface.newsFeedEnabled") }
}
