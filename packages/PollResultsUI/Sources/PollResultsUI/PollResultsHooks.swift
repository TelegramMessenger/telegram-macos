import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputView
import LoomUI

public struct PollResultsHooks {
    public var agentRewrite: ((Int64, PeerId, String) -> Signal<String, NoError>?)?
    public var agentGlow: ((LoomView, CGRect, CGFloat) -> () -> Void)?

    public init() {}

    public private(set) static var shared = PollResultsHooks()

    public static func install(_ hooks: PollResultsHooks) {
        assert(Thread.isMainThread, "PollResultsHooks.install must be called on the main thread")
        shared = hooks
    }
}
