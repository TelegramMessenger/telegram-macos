#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import TelegramCore
import XCTest
@testable import ChatMessageContent

final class ArticlePressTests: ArticleTestCase {
    func testAPressBesideTheTextReachesTheParentOnce() throws {
        let sample = layout([.paragraph(.url(text: .plain("Read more"), url: url, webpageId: nil))])
        let preview = try host(sample).view, size = CGSize(width: sample.contentSize.width, height: sample.contentSize.height + 40)
        let window = PortableWindow(size: size), parent = Receiver(frame: CGRect(origin: .zero, size: size))
        window.root.addSubview(parent)
        parent.addSubview(preview.view)
        preview.view.frame = parent.bounds
        preview.view.updateNow()
        let beside = CGPoint(x: size.width / 2, y: size.height - 10)
        XCTAssertNil(target(preview, at: beside))
        for kind in [LoomEventKind.primaryDown, .primaryDragged, .primaryUp] { _ = window.send(HandedOnEvent(kind, at: beside, in: window)) }
        XCTAssertEqual(parent.received, [.primaryDown, .primaryDragged, .primaryUp])
    }
}

private final class HandedOnEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    let eventWindow: LoomHostWindow?
    let locationInWindow: CGPoint
    let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, -10, 1)
    let timestamp: TimeInterval = 0, eventNumber = 0, clickCount = 1, keyCode: UInt16 = 0
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = -10, magnification: CGFloat = 0, rotation: Float = 0
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
    let characters: String? = nil, charactersIgnoringModifiers: String? = nil

    init(_ kind: LoomEventKind, at point: CGPoint, in window: LoomHostWindow) { (eventKind, locationInWindow, eventWindow) = (kind, point, window) }
}

private final class Receiver: LoomHostView {
    var received: [LoomEventKind] = []
    override func deliver(_ event: LoomInputEvent) { received.append(event.eventKind) }
}
#endif
