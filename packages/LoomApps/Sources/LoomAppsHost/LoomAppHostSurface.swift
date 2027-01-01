import Foundation
import LoomUI

protocol LoomAppHostSurface: AnyObject {
    var contentBoundsSize: CGSize? { get }
    var isContained: Bool { get }
    func attach(_ host: LoomAppHost)
    func openWindow(title: String, size: CGSize, minSize: CGSize, dark: Bool)
    func setApplicationIcon(_ data: Data, expectedWidth: Int, expectedHeight: Int)
    func applyAppearance(dark: Bool)
    func show(_ view: any LoomPageView)
    func showNotice(_ view: any LoomPageView)
    func terminate()
}
