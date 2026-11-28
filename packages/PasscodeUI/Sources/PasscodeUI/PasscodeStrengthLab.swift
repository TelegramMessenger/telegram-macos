#if DEBUG
import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI

public final class PasscodeStrengthLab {
    private let passcode = ValuePromise<String>("", ignoreRepeated: true)
    public let controller: InputDataController

    public init() {
        let signal = passcode.get() |> map { passcode -> InputDataSignalValue in
            return InputDataSignalValue(entries: passcodeInstallEntries(passcode: passcode))
        }
        self.controller = InputDataController(dataSignal: signal, title: "Passcode")
    }

    public func set(passcode: String) {
        self.passcode.set(passcode)
    }
}
#endif
