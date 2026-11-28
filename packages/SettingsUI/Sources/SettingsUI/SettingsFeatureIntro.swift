import Cocoa

public struct SettingsFeatureIntro {
    public struct Row {
        public let icon: CGImage
        public let title: String
        public let text: String
    }

    public struct Toggle {
        public let icon: CGImage?
        public let title: String
        public let text: String?
        public let isOn: Bool
    }

    public let headerImage: CGImage?
    public let headerColor: NSColor
    public let title: String
    public let text: String
    public let rows: [Row]
    public let toggle: Toggle?
    public let footer: String?
    public let confirmTitle: String
    public let cancelTitle: String?
    public let confirm: (Bool) -> Void
}
