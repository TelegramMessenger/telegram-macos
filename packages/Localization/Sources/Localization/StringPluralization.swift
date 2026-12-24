import NumberPluralization

typealias PluralizationForm = NumberPluralizationForm

extension NumberPluralizationForm {
    var name: String { rawValue }
}

func presentationStringsPluralizationForm(_ lc: UInt32, _ value: Int32) -> PluralizationForm {
    value == 0 ? .zero : numberPluralizationForm(lc, value)
}
