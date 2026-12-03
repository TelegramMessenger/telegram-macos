import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import AppAnalytics
import LoomCore

public func selectivePrivacyPeersController(_ context: any AccountContextProtocol, title: String, initialPeers: [PeerId: SelectivePrivacyPeer], premiumUsers: Bool?, enableForBots: Bool?, feeExceptions: Bool = false, updated: @escaping ([PeerId: SelectivePrivacyPeer]) -> Void) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let library = SelectivePrivacyPeersLoomLibrary.make(context: context, title: title, initialPeers: initialPeers, premiumUsers: premiumUsers, enableForBots: enableForBots, updated: updated)
    let analytics: AnalyticsScreen = feeExceptions ? .settingsPrivacyMessagesFeeExceptions : .settingsPrivacyExceptions
    return LoomScreens.make(settingsLoomScreen("settings.privacy.exceptions"), environment: environment, account: context, title: title, libraries: library.libraries, images: library.images, meta: ["analytics": .string(analytics.rawValue)])
}
