@testable import ChatCore
import ChatHistoryPosition
import HostedRows
import LoomCore
import LoomUI
import PlatformServices
import XCTest

final class HistoryHeightTests: XCTestCase {
    private final class Row: HostedRowItem {
        override var stableId: AnyHashable { 1 }
        override var height: CGFloat { 2000 }
    }

    private final class Surface: ChatLoomHistorySurface {
        private let page = LoomApplicationPage(id: "test.history.height", document: Document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 400, height: 800), trust: .app)
        var surfaceView: any LoomPageView { page.platformView }
        let surfaceHasLoomScroll = true; var surfaceDistance: CGFloat? = 0, height: CGFloat = 800
        func surfaceLoomOffsets(scale: PixelScale, rowCount: Int) -> (model: Px, presented: Px)? {
            let offset = scale.px(Double(2000 - height - surfaceDistance!))
            return (offset, offset)
        }
        func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat? { 2000 - height - scale.points(target) }
        func surfaceLayout(frame: CGRect, insets: PlatformEdgeInsets) { height = frame.height }
        func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {}
        func surfaceShow(distance: CGFloat, position: ChatHistoryRowPosition?) { surfaceDistance = distance }
        func surfaceAnimate(distance: CGFloat, position: ChatHistoryRowPosition?, from start: CGFloat?, duration: Double, timing: PlatformCurve, completion: @escaping (Bool) -> Void) {}
        func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) {}
        func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) {}
        func surfaceReload(_ item: HostedRowItem) {}
        func surfaceDidMeasure(width: CGFloat) {}
        func surfaceIsRealized(_ item: HostedRowItem) -> Bool { true }
        func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool { false }
    }

    func testAScrolledChatKeepsItsPlaceWhenItsHeightChanges() {
        let model = ChatLoomHistoryModel(frame: CGRect(x: 0, y: 0, width: 400, height: 800)), surface = Surface()
        model.surface = surface
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, Row(CGSize(width: 400, height: 800)))], updated: [], state: .down(false)))
        model.positionBridge.inputStep(.wheel, settleAfter: 1)
        for height: CGFloat in [500, 800] {
            model.container.frame.size.height = height
            XCTAssertEqual(surface.height, height)
            XCTAssertEqual(model.positionBridge.engine.offsetPx, model.positionBridge.engine.lines.scale.px(Double(2000 - height)))
        }
    }
}
