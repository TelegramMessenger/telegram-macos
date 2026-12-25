import Foundation
import PlatformServices

public protocol LinkExecutor: AnyObject {
    var processURL: (Any) -> Void { get }
    var resolveLink: (Any) -> String? { get }
    var copyAttributedString: (NSAttributedString) -> Bool { get }
    var translation: ((String, PlatformWindow) -> (() -> Void)?)? { get }
    init()
    func copyTitle(of link: Any, text: String) -> String
}
