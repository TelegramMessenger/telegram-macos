import Foundation
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputView
import LoomUI

public enum PollResultsHooks {
    public static var agentRewrite: ((Int64, PeerId, String) -> Signal<String, NoError>?)?
    public static var agentGlow: ((LoomView, CGRect, CGFloat) -> () -> Void)?
}
