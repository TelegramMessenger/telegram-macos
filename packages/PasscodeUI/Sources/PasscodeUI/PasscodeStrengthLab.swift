#if DEBUG
import Cocoa
import TGUIKit
import InputDataUI
import LoomCore

public final class PasscodeStrengthLab {
    public let controller: ViewController
    private let screen: LoomScreenController

    public init?(environment: LoomUIEnvironment) {
        PasscodeLoomScreens.ensureRegistered()
        guard let screen = LoomScreens.controller("settings.passcode", environment: environment) as? LoomScreenController else {
            return nil
        }
        self.screen = screen
        self.controller = screen
    }

    public func set(passcode: String) {
        _ = screen.handle("input", [.string("new"), .string(passcode)])
    }
}
#endif
