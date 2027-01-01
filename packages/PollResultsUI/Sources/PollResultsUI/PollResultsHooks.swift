import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputView
import LoomUI

public enum PollResultsHooks {
    public static var agentRewrite: ((Int64, EnginePeer.Id, String) -> Signal<String, NoError>?)?
    public static var agentGlow: ((any LoomPageView, CGRect, CGFloat) -> () -> Void)?
}
