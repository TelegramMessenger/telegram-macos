import InAppSettings

extension UniversalVideoContentVideoQuality {
    public init?(rawValue: Int) {
        guard rawValue >= -1 else { return nil }
        self = rawValue == -1 ? .auto : .quality(rawValue)
    }

    public var rawValue: Int {
        switch self {
        case .auto: return -1
        case let .quality(value): return value
        }
    }
}

extension DeviceSettings {
    public static var videoQuality: UniversalVideoContentVideoQuality {
        get { UniversalVideoContentVideoQuality(rawValue: videoQualityValue) ?? .auto }
        set { videoQualityValue = newValue.rawValue }
    }
}
