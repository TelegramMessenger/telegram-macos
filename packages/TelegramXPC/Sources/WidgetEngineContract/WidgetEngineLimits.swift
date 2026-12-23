import Foundation

package enum WidgetEngineLimits {
    package static let page = 4 << 20
    package static let message = 1 << 20
    package static let batch = (32 << 20) - 128
    package static let nesting = 24
    package static let field = 4096
    package static let log = 4000
    package static let argument = 256
    package static let walletField = 8192
    package static let name = 64
    package static let input = 16 << 20
    package static let callbacks = batch + (64 << 10)
    package static let pendingCallbacks = 1024
    package static let sessions = 256
    package static let waitingRequests = 4
    package static let timeout: TimeInterval = 30
}
