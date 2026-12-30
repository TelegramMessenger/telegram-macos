import Foundation
import InAppSettings
import LoomNavigation
import LoomUI
import PlatformServices
import SwiftSignalKit

final class StartScale: LoomHostView {
    private let values = ValuePromise<CGFloat>(ignoreRepeated: true)
    private let interface = (DeviceSettings.interfaceScaleSignal |> deliverOnMainQueue).start(next: LoomWindowScale.shared.setPercent)
    var scale: Signal<CGFloat, NoError> { values.get() }

    deinit { interface.dispose() }

    override func viewDidChangeBackingProperties() {
        guard let window else { return }
        System.updateScaleFactor(window.backingScaleFactor)
        values.set(window.backingScaleFactor)
        NotificationCenter.default.post(name: Platform.current.application.notification(.windowDidChangeBacking), object: window)
    }
}
