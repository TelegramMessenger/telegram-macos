import Foundation; import PlatformServices
import LoomCore
import LoomUI
import PickerHitTest

class EntertainmentHostedPageControl: LoomSlotControl {
    let nativeHost: LoomHost
    private var axisLock = PickerAxisLock()

    var followsAncestorMotion: Bool { true }

    init(hosting host: LoomHost, scroll: LoomView? = nil) {
        nativeHost = host
        scroll?.onUnconsumedScrollWheel = { [weak self] event in event.platformEvent.map { self?.swallows($0) == true } == true }
    }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {}

    private func swallows(_ event: PlatformInputEvent) -> Bool {
        let phase = event.scrollPhase, momentum = event.momentumScrollPhase
        return axisLock.swallows(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                 starts: phase == .began || phase == .mayBegin || (phase == .none && momentum == .none),
                                 ends: [phase, momentum].contains { $0 == .ended || $0 == .cancelled })
    }
}
