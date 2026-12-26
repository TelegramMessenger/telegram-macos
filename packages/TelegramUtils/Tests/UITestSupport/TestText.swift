import LoomCore
import LoomUI

public enum TestText {
    public static func installMeasurement() {
        guard let texts = LoomUIContext(theme: .light, localize: { $0 }).makeEnvironment() as? LoomSpanTextLayout else { preconditionFailure("The tests can't measure text") }
        for name in ["text.measure", "text.size"] {
            LoomStandardLibrary.environmentQueries[name] = { arguments, environment in
                LoomTextMeasure.hostMeasurement(name, arguments, layout: environment as? LoomSpanTextLayout ?? texts) ?? .null
            }
        }
    }
}
