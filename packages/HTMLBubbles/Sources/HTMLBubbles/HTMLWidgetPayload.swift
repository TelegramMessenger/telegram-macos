import Foundation
import zlib
import WidgetRenderXPC

public enum HTMLWidgetTestMode {
    public static let usesPreviousBehavior: Bool = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }
        return value("-PerfLab") == "chat-navigation" && value("-PerfLabScenarios") == "manual" && value("-PerfLabSyntheticWidgets") != nil && value("-PerfLabWidgetBehavior") == "old"
        #else
        return false
        #endif
    }()
}

public enum HTMLWidgetPayload {
    public static let maximumHTMLSize = 4 * 1024 * 1024
    public static let minimumWidth: CGFloat = 200
    public static let minimumHeight: CGFloat = 50
    public static let maximumHeight: CGFloat = 600

    public static let unlimitedHeight: CGFloat = 16_384

    public static func clampedHeight(_ height: CGFloat, maximum: CGFloat = maximumHeight) -> CGFloat {
        return min(max(height, minimumHeight), maximum)
    }

    static func compressedSize(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else {
            return 0
        }
        var capacity = compressBound(uLong(bytes.count))
        var output = [UInt8](repeating: 0, count: Int(capacity))
        let status = bytes.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compress2(destination.baseAddress, &capacity, source.baseAddress, uLong(source.count), Z_BEST_COMPRESSION)
            }
        }
        return status == Z_OK ? Int(capacity) : bytes.count
    }

    public static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        WidgetPayloadDecoder.shared.decode(payload, gzipOnly: HTMLWidgetTestMode.usesPreviousBehavior, completion: completion)
    }
}
