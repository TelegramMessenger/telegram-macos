import Foundation
import LottieRenderCore
import TelegramRust

package func prepareLottieInput(_ data: Data, options: LottieRenderOptions, inflateGzip: (Data, Int) -> Data?) -> String? {
    guard !data.isEmpty, data.count <= LottieRenderLimits.maximumJSONSize, options.isValid else { return nil }
    let decoded: Data
    if data.starts(with: [0x1f, 0x8b]) {
        guard let inflated = inflateGzip(data, options.maximumOutputSize) else { return nil }
        decoded = inflated
    } else {
        decoded = data
    }
    guard decoded.count <= options.maximumOutputSize else { return nil }
    guard options.color != nil || options.fitzModifier != nil else { return String(data: decoded, encoding: .utf8) }
    if decoded.isEmpty { return "" }
    let flags: UInt64 = (options.fitzModifier != nil ? 1 : 0) | (options.color != nil ? 2 : 0)
    let color = options.color ?? [0, 0, 0]
    let config: [UInt64] = [
        flags,
        UInt64(options.maximumOutputSize),
        UInt64(bitPattern: Int64(options.fitzModifier ?? 0)),
        color[0].bitPattern,
        color[1].bitPattern,
        color[2].bitPattern,
    ]
    guard let handle = telegram_sticker_open(0, config, config.count * 8).object else { return nil }
    defer { _ = loom_bridge_free(handle) }
    let input = Array(decoded)
    guard let output = telegram_sticker_prepare(handle, input, input.count).bytes else { return nil }
    return String(decoding: output, as: UTF8.self)
}
