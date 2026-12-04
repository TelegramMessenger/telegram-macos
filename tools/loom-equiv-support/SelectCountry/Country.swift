struct Country {
    struct CountryCode {
        let code: String
        let prefixes: [String]
        let patterns: [String]
    }

    let id: String
    let name: String
    let localizedName: String?
    let countryCodes: [CountryCode]
    let hidden: Bool
}
