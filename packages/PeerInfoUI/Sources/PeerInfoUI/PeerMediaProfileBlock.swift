import Cocoa
import AppAnalytics
import SwiftSignalKit
import TelegramLinks
import TGUIKit

protocol PeerMediaProfileBlock: ViewController {
    var profileBlockView: View { get }
    func setAccessibilityHost(_ host: AnyObject?)

    var isProfileBlockVisible: Bool { get }
    func setProfileBlockVisible(_ visible: Bool)
    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?)
    var stackedBarButtons: [ImageButton] { get }
    var profileCenterBarView: BarView? { get }
    var embeddedSubtitleChanged: (() -> Void)? { get set }
    var profileSubtitle: ProfileMediaSubtitle { get }
    var tabsValue: Signal<PeerMediaTabsData, NoError> { get }

    func setMode(_ mode: PeerMediaCollectionMode)
    func selectStoryAlbum(_ album: Int32)
    func selectGiftsAlbum(_ album: Int32)
    func escapeSelection() -> KeyHandlerResult
    func inheritAnalyticsContext(_ inherited: AnalyticsContext)

    var headerOverflow: CGFloat? { get set }
    var mainTable: PageScrollable? { get }
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? { get set }
    var unableToHide: Bool { get }
}
