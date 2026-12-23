import Foundation
import SwiftSignalKit

@available(macOS 10.15, *)
extension FileDownload {
    public static func getFileSize(url: String) -> Signal<Int64?, NoError> {
        guard #available(macOS 14.0, *) else { return .single(nil) }
        return Signal { subscriber in
            let task = getFileSize(url: url) { size in
                subscriber.putNext(size)
                subscriber.putCompletion()
            }
            return ActionDisposable { task?.cancel() }
        }
    }
}
