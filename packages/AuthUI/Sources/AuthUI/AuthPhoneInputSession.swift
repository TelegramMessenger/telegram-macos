import InputDataUI
import LoomCore
import PhoneInputComponents
import TelegramCore

public final class AuthPhoneInputSession {
    private let fields = AuthPhoneFields()

    public init() {}

    public var onChange: (() -> Void)? {
        get { fields.onChange }
        set { fields.onChange = newValue }
    }

    public var submissionValue: String { fields.submissionValue }

    public func setCountries(_ countries: [Country]) {
        fields.setCountries(countries)
    }

    public func selectCountry(id: String) {
        fields.selectCountry(id: id)
    }

    public func refresh() {
        fields.refresh()
    }

    public func stateValues() -> [String: Value] {
        fields.stateValues()
    }

    public func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        AuthPhoneFieldLoomControl.environment(base, fields: fields)
    }
}
