#if canImport(AppKit)
import LoomAppKit
#endif
@_exported import UITestSupport
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices

extension TestWindow {
    static func hosting(_ view: LoomPlatformView) -> TestWindow {
        let window = TestWindow.make(view.bounds.size, titled: true)
        window.show(view)
        return window
    }

    func show(_ view: LoomPlatformView) {
        #if canImport(AppKit)
        contentView = view
        #else
        root.addSubview(view)
        #endif
    }

    func mount(_ host: LoomHost) {
        #if canImport(AppKit)
        host.appKitView.map { contentView?.addSubview($0) }
        #else
        (host as? LoomHostView).map(root.addSubview)
        #endif
    }
}
