import AppAnalytics
import ChatHistoryModel
import ChatUI
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public func PeerMediaListLoomController(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, tags: MessageTags, chatInteraction: ChatInteraction, search: PeerMediaListSearch, profileTheme: Signal<PeerMediaProfileColors?, NoError>, analyticsContext: AnalyticsContext) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let fileEnvironment = tags == .file ? environment.derived {
        var context = environment.refreshTheme()
        context.theme.nativeFonts["fileRowTitle"] = .medium(13)
        context.theme.nativeFonts["fileRowMetadata"] = .normal(12.5)
        context.theme.nativeFonts["fileRowFinder"] = .normal(13)
        return context
    } : environment
    let screen = PeerMediaListLoomLibrary.make(context: context, peerId: peerId, threadInfo: threadInfo, tags: tags, chatInteraction: chatInteraction, search: search, profileTheme: profileTheme, analyticsContext: analyticsContext)
    return LoomScreens.make(.bundled(id: "peermedia.list", bundle: .module), environment: fileEnvironment, account: context, libraries: screen.libraries, layers: screen.layers, images: screen.images) as? LoomScreenController
}
