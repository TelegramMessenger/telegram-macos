import InputDataUI
import Foundation; import PlatformServices
import LoomApp
import TelegramContext

struct ReactionPickerReveal {
    static let duration = makePlan()("readDuration")["value"]?.asFiniteDouble ?? 0

    static func makePlan() -> LoomMotionPlan {
        LoomMotionPlan("entertainment.reactions.popup", bundle: .module)
    }

    static func rectValue(_ rect: CGRect) -> Value {
        ["x": .double(rect.minX), "y": .double(rect.minY), "width": .double(rect.width), "height": .double(rect.height)]
    }

    static func rect(_ value: Value?) -> CGRect? {
        guard case let .record(fields)? = value,
              let x = fields["x"]?.asFiniteDouble, let y = fields["y"]?.asFiniteDouble,
              let width = fields["width"]?.asFiniteDouble, let height = fields["height"]?.asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private let plan: LoomMotionPlan
    let source: CGRect

    init?(source: CGRect, target: CGRect) {
        let plan = Self.makePlan()
        guard plan("startReveal", Self.rectValue(source), Self.rectValue(target), .bool(false))["value"] != nil else { return nil }
        self.plan = plan
        self.source = source
    }

    func frame(at elapsed: CFTimeInterval) -> CGRect? {
        Self.rect(.record(plan("sample", .double(elapsed))))
    }

    static func makeMotion(_ context: any AccountContextProtocol) -> LoomEmbeddedScreen? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        return LoomEmbeddedScreen(.bundled(id: "entertainment.reactions.popup", bundle: .module), environment: environment, account: nil,
                                  frame: CGRect(x: 0, y: 0, width: 1, height: 1), automaticallyUpdatesAppearance: false,
                                  prefetchImages: false, rendersInitially: false, mountsPlatformView: true)
    }
}
