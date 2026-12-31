import Foundation
import LoomCore

public enum LoomSandboxViews {
    public enum Profile: String {
        case plugin
        case pluginBackground
        case widget
        case overlay
    }

    public struct Blocked {
        public let name: String
        public let profiles: Set<Profile>
        public let reason: String
    }

    public static let views: [String] = [
        "VStack", "HStack", "ZStack", "Group", "Spacer", "Divider", "Text", "Image", "Rectangle", "Circle",
        "Button", "Toggle", "TextField", "SearchField", "TokenField", "TimePicker", "ColorPicker",
        "Slider", "StepSlider", "Segments", "Progress", "RadialProgress", "InfiniteProgress", "Spinner",
        "ScrollView", "Pager", "List", "LazyGrid", "HList", "Grid", "Wrap", "ViewThatFits",
        "PieChart", "Chart", "ChartPreview", "ChartLegend", "VoiceBlob", "FireTimer"
    ]

    public static let foregroundViews: [String] = ["Scene3D", "Particles"]

    public static let widgetViews: [String] = ["Scene3D", "Particles"]

    public static let overlayViews: [String] = [
        "VStack", "HStack", "ZStack", "Group", "Spacer", "Text", "Image", "Rectangle", "Circle", "Button",
        "Grid", "Wrap", "VoiceBlob", "Scene3D", "Particles"
    ]

    public static let materials: [String] = ["glass", "window", "light", "dark", "ultraDark", "hudWindow", "titlebar", "menu"]

    public static let maximumSurfaces = 16

    public static func allowedViews(_ profile: Profile) -> [String] {
        switch profile {
        case .plugin: return views + foregroundViews
        case .pluginBackground: return views
        case .widget: return views + widgetViews
        case .overlay: return overlayViews
        }
    }

    public static let blocked: [Blocked] = [
        Blocked(name: "Media", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it plays account photos and videos through the app's media players, which reaches host data"),
        Blocked(name: "CodeField", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it imitates Telegram's sign-in code entry, a phishing risk; use TextField"),
        Blocked(name: "Svg", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "compiled vector paths are not bounded by the add-on budget; use SF Symbols or package images"),
        Blocked(name: "Scene3D", profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: "Particles", profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: ".shader", profiles: [.plugin, .pluginBackground, .widget],
                reason: "shaders are only available in screen overlays, which use the built-in shaders under a GPU time budget"),
        Blocked(name: "Physics", profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: "Physics", profiles: [.overlay],
                reason: "screen overlays stay on screen for long; physics runs as one-shot effects in add-on pages, panels and tabs, and continuously only in message widgets, which pause off screen"),
        Blocked(name: "Sprite and Tilemap", profiles: [.pluginBackground, .overlay],
                reason: "game art runs a continuous game clock; it is only available in message widgets and in continuous Physics in add-on pages"),
        Blocked(name: ".rasterize", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "bitmaps of any size can exhaust memory"),
        Blocked(name: ".replicate", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "replicated layers multiply past the view budget"),
        Blocked(name: ".onDrop", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it would receive files and text dragged from Telegram and other apps"),
        Blocked(name: "markdown and rich text", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "links and mentions in rich text open app destinations without the link allowlist"),
        Blocked(name: ".mask(content)", profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "view masks are not reviewed for add-ons yet"),
        Blocked(name: "sound", profiles: [.widget, .overlay],
                reason: "message widgets and screen overlays play no sound")
    ]

    public static var surfaceGuide: String {
        "Glass and materials: .glass(radius:, tint:, tintAlpha:, appearance:, interactive:), .glassGroup(spacing:) around several glass views, .backdrop(material:) with \(materials.dropFirst().joined(separator: ", ")); at most \(maximumSurfaces) per document, not inside for loops or lists. Toggle, StepSlider and glass use the app's native controls."
    }

    public static func notAllowed(_ profile: Profile) -> String {
        blocked.filter { $0.profiles.contains(profile) }.map { "\($0.name) (\($0.reason))" }.joined(separator: "; ")
    }
}
