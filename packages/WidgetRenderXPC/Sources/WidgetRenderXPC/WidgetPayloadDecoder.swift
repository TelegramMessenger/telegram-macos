import Foundation
import PlatformServices
import WidgetRenderContract

public final class WidgetPayloadDecoder {
    public static let maximumBytes = WidgetRenderLimits.maxPayloadBytes
    public static let shared = WidgetPayloadDecoder { Platform.current.isolatedService(WidgetServiceHelper.helper) }
    private static let timeLimit: TimeInterval = 5
    private let queue = DispatchQueue(label: "org.telegram.WidgetPayload", qos: .userInitiated)
    private let service: () -> IsolatedService

    public init(service: @escaping () -> IsolatedService) { self.service = service }

    public func decode(_ payload: Data, gzipOnly: Bool = false, completion: @escaping (String?) -> Void) {
        let priority = IsolatedRequestPriority.current
        queue.async { [service] in
            let request = WidgetRenderRequest.decodePayload(payload: payload, gzipOnly: gzipOnly)
            guard let body = request.encode()?.body else { return completion(nil) }
            service().submit(.decodeWidgetPayload, payload: body, timeout: Self.timeLimit, priority: priority) { result in
                guard let reply = try? result.get(), case let .payload(html)? = request.decodeReply(reply) else { return completion(nil) }
                completion(html)
            }
        }
    }
}
