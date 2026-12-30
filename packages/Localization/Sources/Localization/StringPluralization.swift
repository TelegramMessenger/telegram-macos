import TelegramRust

func presentationStringsPluralizationForm(_ lc: UInt32, _ value: Int32) -> PluralizationForm {
    value == 0 ? .zero : numberPluralizationForm(lc, value)
}
