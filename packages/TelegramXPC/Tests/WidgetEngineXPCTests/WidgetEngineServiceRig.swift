import PlatformServices
import WidgetRenderContract
@testable import WidgetEngineServer

extension WidgetEngineRig {
    convenience init(_ service: WidgetEngineService) {
        self.init { $0 == .engine ? service.engine(on: $1) : service.validator(on: $1) }
    }
}
