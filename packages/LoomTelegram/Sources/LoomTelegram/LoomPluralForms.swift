import NumberPluralization

public struct LoomPluralForms {
    private static let million: UInt = 1_000_000
    private let language: UInt32

    public init(language: String) {
        self.language = languageCodehash(language)
    }

    public func suffixes(for count: Int) -> [String] {
        let count = count.magnitude
        let number = Int32(count < Self.million ? count : Self.million + count % Self.million)
        let form = numberPluralizationForm(language, number)
        return ((count == 0 ? [.zero] : []) + [form, .other]).map { "_" + $0.rawValue }
    }
}
