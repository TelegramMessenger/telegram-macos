import Foundation
import WidgetRenderContract
#if canImport(BoundedInflateNative)
import BoundedInflateNative
private typealias Inflate = NativeBoundedInflate
#else
import BoundedInflate
private typealias Inflate = BoundedInflate
#endif

public enum WidgetPayload {
    public static func decode(_ payload: Data, gzipOnly: Bool) -> String? {
        guard !payload.isEmpty, payload.count <= WidgetRenderLimits.maxPayloadBytes else { return nil }
        return Inflate.decompress(payload, format: gzipOnly ? .gzip : .automatic, maximumOutputSize: WidgetRenderLimits.maxPayloadBytes).flatMap { String(data: $0, encoding: .utf8) }
    }
}
