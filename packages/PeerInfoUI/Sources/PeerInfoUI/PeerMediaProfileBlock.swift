import Foundation
import InputDataUI

struct ProfileMediaSubtitle: Equatable {
    let text: String
    let size: CGFloat?
    let tabId: Int32?
    let tabIndex: Int?
}

protocol PeerMediaProfileBlock: AnyObject {
    var profileBlockScreen: LoomScreenController { get }
    var profileBlockFrame: NSRect { get set }
    var paneOwner: ObjectIdentifier? { get set }
    func setAccessibilityHost(_ host: AnyObject?)

    var isProfileBlockVisible: Bool { get }
    func setProfileBlockVisible(_ visible: Bool)
    var profileSubtitle: ProfileMediaSubtitle { get }

    var headerOverflow: CGFloat? { get set }
    var mainTable: LoomScreenController? { get }
    var currentMainPage: ((LoomScreenController?, Bool, Bool) -> Void)? { get set }
    var unableToHide: Bool { get }
}
