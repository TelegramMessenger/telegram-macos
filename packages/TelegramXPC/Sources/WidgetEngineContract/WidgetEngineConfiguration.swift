import PlatformServices

package struct WidgetEngineConfiguration: Equatable {
    package var width, height, scale: Double
    package var theme: String
    package var locale = "en-US"
    package var features: Set<String> = []
    package var memoryLimitBytes = 8 << 20, maximumTimers = 64
    package var cpuLimit = 500.0, cpuQuota = 300.0, cpuQuotaWindow = 1000.0, cpuKillAfter = 0.0, mainThreadQuota = 100.0
    package var isVisible = true, isStrict = true, isProfile = false, isCopy = false, isPreview = false
    package var canQuery = false, canQueryInBackground = false, hasWallet = false, isViewerPremium = false
    package var contentSafeArea = [Double](repeating: 0, count: 6)
    package var themeParameters: [String: String] = [:], localStorage: [String: String] = [:], sessionStorage: [String: String] = [:]
    package var chatData, publicData, chatType, viewerFirstName, viewerLastName, viewerUsername: String?
    package var viewerID: Int64?

    package init(width: Double, height: Double, scale: Double, theme: String) {
        self.width = width
        self.height = height
        self.scale = scale
        self.theme = theme
    }
}

extension WidgetEngineConfiguration: WidgetWireValue {
    package func write(to writer: inout IsolatedWriter) {
        writer.put([
            width, height, scale, theme, locale, features.sorted(), memoryLimitBytes, maximumTimers,
            cpuLimit, cpuQuota, cpuQuotaWindow, cpuKillAfter, mainThreadQuota,
            isVisible, isStrict, isProfile, isCopy, isPreview, canQuery, canQueryInBackground, hasWallet, isViewerPremium,
            contentSafeArea, themeParameters, localStorage, sessionStorage,
            chatData, publicData, chatType, viewerFirstName, viewerLastName, viewerUsername, viewerID,
        ])
    }

    init(_ reader: inout IsolatedReader) throws {
        typealias Limits = WidgetEngineLimits
        self.init(width: try reader.double(), height: try reader.double(), scale: try reader.double(), theme: try reader.string(maximum: Limits.name))
        locale = try reader.string(maximum: 128)
        features = Set(try reader.array(maximum: 256) { try $0.string(maximum: Limits.field) })
        memoryLimitBytes = try reader.number(in: 1 ... 512 << 20)
        maximumTimers = try reader.number(in: 0 ... 4096)
        for duration in [\Self.cpuLimit, \.cpuQuota, \.cpuQuotaWindow, \.cpuKillAfter, \.mainThreadQuota] {
            self[keyPath: duration] = try reader.double()
            try reader.check((0 ... 1e9).contains(self[keyPath: duration]))
        }
        for flag in [\Self.isVisible, \.isStrict, \.isProfile, \.isCopy, \.isPreview, \.canQuery, \.canQueryInBackground, \.hasWallet, \.isViewerPremium] {
            self[keyPath: flag] = try reader.bool()
        }
        contentSafeArea = try reader.array(maximum: 6) { try $0.double() }
        for map in [\Self.themeParameters, \.localStorage, \.sessionStorage] { self[keyPath: map] = try reader.strings() }
        for text in [\Self.chatData, \.publicData] { self[keyPath: text] = try reader.text(maximum: Limits.message) }
        for text in [\Self.chatType, \.viewerFirstName, \.viewerLastName, \.viewerUsername] { self[keyPath: text] = try reader.text(maximum: Limits.field) }
        viewerID = try reader.optional { try $0.integer() }
        try reader.check(WidgetEngineMessage<Self>.viewport(width: width, height: height, dpr: scale).isAdmitted && contentSafeArea.count == 6
            && chatType.map(["private", "group", "supergroup", "channel"].contains) ?? true)
    }
}
