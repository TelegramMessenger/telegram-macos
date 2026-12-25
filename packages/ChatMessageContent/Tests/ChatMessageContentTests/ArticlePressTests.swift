#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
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
        for kind in [PlatformEventKind.mouseDown, .mouseDragged, .mouseUp] { window.sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, location: beside)) }
        XCTAssertEqual(parent.received, [.primaryDown, .primaryDragged, .primaryUp])
    }
}

private final class Receiver: LoomHostView {
    var received: [LoomEventKind] = []
    override func deliver(_ event: LoomInputEvent) { received.append(event.eventKind) }
}
#endif
