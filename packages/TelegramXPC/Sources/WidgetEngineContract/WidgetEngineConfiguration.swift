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

    init(_ row: inout WidgetRow) {
        self.init(width: row.double(), height: row.double(), scale: row.double(), theme: row.text())
        locale = row.text()
        features = Set(row.list { $0.text() })
        (memoryLimitBytes, maximumTimers) = (row.number(), row.number())
        (cpuLimit, cpuQuota, cpuQuotaWindow, cpuKillAfter, mainThreadQuota) = (row.double(), row.double(), row.double(), row.double(), row.double())
        for flag in [\Self.isVisible, \.isStrict, \.isProfile, \.isCopy, \.isPreview, \.canQuery, \.canQueryInBackground, \.hasWallet, \.isViewerPremium] {
            self[keyPath: flag] = row.flag()
        }
        contentSafeArea = (0 ..< 6).map { _ in row.double() }
        for map in [\Self.themeParameters, \.localStorage, \.sessionStorage] {
            self[keyPath: map] = Dictionary(row.list { ($0.text(), $0.text()) }) { first, _ in first }
        }
        for text in [\Self.chatData, \.publicData, \.chatType, \.viewerFirstName, \.viewerLastName, \.viewerUsername] {
            self[keyPath: text] = row.optional { $0.text() }
        }
        viewerID = row.optional { Int64($0.number()) }
    }
}
