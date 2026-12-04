import Cocoa
import Postbox

protocol ChatFloatingAvatarRow: ChatHistoryMessageRow {
    var leftInset: CGFloat { get }
    var nameHide: String? { get }
    func openInfo()
}
