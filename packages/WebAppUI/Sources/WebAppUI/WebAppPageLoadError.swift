import Foundation
import TelegramCore

private let webKitErrorDomain = "WebKitErrorDomain"
private let webKitFrameLoadInterruptedByPolicyChange = 102

func webAppPageLoadError(_ error: NSError) -> RequestWebViewError? {
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
        return nil
    }
    if error.domain == webKitErrorDomain && error.code == webKitFrameLoadInterruptedByPolicyChange {
        return nil
    }
    return .generic
}
