import Foundation
import LoomNavigation
import LoomUI
import PlatformServices
import SwiftSignalKit

final class StartScale: LoomHostView {
    private let values = ValuePromise<CGFloat>(ignoreRepeated: true)
    var scale: Signal<CGFloat, NoError> { values.get() }

    override func viewDidChangeBackingProperties() {
        guard let window else { return }
        System.updateScaleFactor(window.backingScaleFactor)
        values.set(window.backingScaleFactor)
        NotificationCenter.default.post(name: Platform.current.application.notification(.windowDidChangeBacking), object: window)
    }
}
