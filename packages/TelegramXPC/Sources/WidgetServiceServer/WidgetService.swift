import Foundation
import IsolatedXPC
import PlatformServices
import WidgetEngineServer
import WidgetRenderContract
import WidgetRenderCore
import WidgetRenderServer

public enum WidgetService {
    public static func run() -> Never {
        XPCIsolatedHelper.run(WidgetServiceHelper.helper, prepare: WidgetRenderService.prepareApplication,
                              channels: host(engines: .configured(), renders: WidgetRenderService()), work: decodePayload)
    }

    static func host(engines: WidgetEngineService, renders: WidgetRenderService) -> IsolatedChannelHost {
        WidgetServiceHelper.host { role, channel in
            switch role {
            case .engine: return engines.engine(on: channel)
            case .renderer: return renders.renderer(on: channel)
            case .validator: return engines.validator(on: channel)
            }
        }
    }

    static func decodePayload(_ request: IsolatedHelperRequest, _ isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard case let .decodePayload(payload, gzipOnly)? = WidgetRenderRequest(.decodePayload, body: request.payload) else { return .failure(.malformedInput) }
        return WidgetPayload.decode(payload, gzipOnly: gzipOnly).flatMap { WidgetRenderReply.payload($0).encode() }.map(Result.success) ?? .failure(.malformedInput)
    }
}
