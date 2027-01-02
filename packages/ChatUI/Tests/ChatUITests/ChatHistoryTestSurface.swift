import Foundation
import HostedRows
import LoomCore
import LoomUI
import PlatformServices
@testable import ChatUI

class ChatHistoryTestSurface: ChatLoomHistorySurface {
    private let page = LoomApplicationPage(id: "test.history.surface", document: Document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 400, height: 400), trust: .app)
    var surfaceView: any LoomPageView { page.platformView }
    weak var model: ChatLoomHistoryModel?; var distance: CGFloat = 0
    var motions: [ChatLoomHistoryMotion] = []
    var removing: [Set<AnyHashable>] = []
    var insertSignals: [Set<AnyHashable>] = []
    var realized = true

    var maxDistance: CGFloat {
        guard let model else { return 0 }
        return max(0, model.listHeight + model.contentInsets.top - model.frame.height)
    }

    var surfaceDistance: CGFloat? { distance }

    func surfacePresent(_ items: [HostedRowItem], animated: Bool, hold: (item: HostedRowItem, rowTop: CGFloat)?, inserted: Set<AnyHashable>, morphing: Set<AnyHashable>) {
        if !inserted.isEmpty { insertSignals.append(inserted) }
    }

    func surfaceShow(distance: CGFloat, position: ChatHistoryRowPosition?) {
        self.distance = min(max(0, distance), maxDistance)
    }

    func surfaceAnimate(distance: CGFloat, position: ChatHistoryRowPosition?, from start: CGFloat?, duration: Double, timing: PlatformCurve, completion: @escaping (Bool) -> Void) {
        self.distance = min(max(0, distance), maxDistance)
        completion(true)
    }

    func surfaceBeginMotion(_ items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable>) { self.removing.append(removing) }
    func surfaceEndMotion(_ motion: ChatLoomHistoryMotion, items: [HostedRowItem], range: NSRange) { motions.append(motion) }
    func surfaceLayout(frame: NSRect, insets: PlatformEdgeInsets) {}
    func surfaceReload(_ item: HostedRowItem) {}
    func surfaceDidMeasure(width: CGFloat) {}
    func surfaceIsRealized(_ item: HostedRowItem) -> Bool { realized }
    func surfacePlayFocus(_ item: HostedRowItem, innerId: AnyHashable?, text: String?, range: NSRange?) -> Bool { false }

    func userScroll(toDistance distance: CGFloat) {
        self.distance = distance
        model?.surfaceDidScroll()
    }
}
