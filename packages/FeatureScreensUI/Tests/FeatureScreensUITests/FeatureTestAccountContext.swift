import Foundation
import BuildConfig
import ChatModeTypes
import ColorPalette
import InAppSettings
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import UITestSupport

final class FeatureTestAccountContext: TestAccountContext, SharedAudioPlayer {
    var offline: Account!, premium = false, audio: APController?, endedAudio = 0
    private lazy var testEngine = TelegramEngine(account: offline)
    private lazy var stars = testEngine.payments.peerStarsContext()
    private lazy var testWindow = FeatureTestWindow(CGSize(width: 400, height: 300))
    override var sharedContext: FeatureTestAccountContext { self }
    override var hostWindow: PlatformWindow { testWindow }
    override var account: Account { offline }
    override var engine: TelegramEngine { testEngine }
    override var starsContext: StarsContext { stars }
    override var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { PeerChannelMemberCategoriesContextsManager(testEngine, account: offline) }
    override var isPremium: Bool { premium }
    var inlineAudioController: Signal<APController?, NoError> { .single(audio) }
    func getAudioPlayer() -> APController? { audio }
    func show(_ controller: APController, attachVisible: ((APController) -> Void)?) { audio = controller }
    func endInlinePlayer(animated: Bool) { endedAudio += 1 }
}
