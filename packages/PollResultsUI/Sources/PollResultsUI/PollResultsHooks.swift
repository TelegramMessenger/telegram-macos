import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputView
import LoomUI

public enum PollResultsHooks {
    public static var agentGlow: ((LoomView, CGRect, CGFloat) -> () -> Void)?
}
