import Foundation
import SwiftSignalKit

public enum InputDataLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("input.urlformatter", bundle: .module)
        LoomScreenRegistry.register("input.values", bundle: .module)
        LoomScreenRegistry.register("input.password", bundle: .module) { context, arguments in
            guard let checker = arguments.native("checker", as: ((String) -> Signal<Never, InputPasswordValueError>).self) else {
                return nil
            }
            return InputPasswordLoomLibrary.make(context: context, checker: checker)
        }
    }
}
