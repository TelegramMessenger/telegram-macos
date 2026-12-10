import InputDataUI
import LoomCore
import TelegramCore

public protocol PassportPhoneFields: AnyObject {
    var onChange: (() -> Void)? { get set }
    var submissionValue: String { get }
    func setCountries(_ countries: [Country])
    func selectCountry(id: String)
    func refresh()
    func stateValues() -> [String: Value]
    func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment
}

public struct PassportPhoneInputHooks {
    public static var shared: PassportPhoneInputHooks?

    public let makeFields: () -> any PassportPhoneFields

    public init(makeFields: @escaping () -> any PassportPhoneFields) {
        self.makeFields = makeFields
    }
}
