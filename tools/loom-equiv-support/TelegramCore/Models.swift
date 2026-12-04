public enum LocalizationEntry {
    case string(key: String, value: String)
    case pluralizedString(key: String, zero: String?, one: String?, two: String?, few: String?, many: String?, other: String)
}

public struct Localization {
    public var entries: [LocalizationEntry]
    public init(entries: [LocalizationEntry]) { self.entries = entries }
}

public struct LocalizationComponent {
    public let languageCode: String
    public let localizedName: String
    public let localization: Localization
    public let customPluralizationCode: String?

    public init(code: String, strings: [String: String]) {
        languageCode = code
        localizedName = code
        customPluralizationCode = code
        localization = Localization(entries: strings.map { .string(key: $0.key, value: $0.value) })
    }
}

public struct LocalizationSettings {
    public var primaryComponent: LocalizationComponent
    public var secondaryComponent: LocalizationComponent?

    public init(primary: LocalizationComponent, secondary: LocalizationComponent?) {
        primaryComponent = primary
        secondaryComponent = secondary
    }
}

public enum TimeZoneList {
    public struct Item: Equatable {
        public let id: String
        public let title: String
        public let utcOffset: Int32

        public init(id: String, title: String, utcOffset: Int32) {
            self.id = id
            self.title = title
            self.utcOffset = utcOffset
        }
    }
}
