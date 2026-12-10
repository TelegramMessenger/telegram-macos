import Foundation
import LoomCore

public enum LoomSandboxViews {
    public enum Profile {
        case plugin
        case pluginBackground
        case widget
        case overlay
    }

    public struct Blocked {
        public let name: String
        public let kinds: Set<NodeKind>
        public let props: Set<PropKey>
        public let profiles: Set<Profile>
        public let reason: String
    }

    public static let views: [String] = [
        "VStack", "HStack", "ZStack", "Group", "Spacer", "Divider", "Text", "Image", "Rectangle", "Circle",
        "Button", "Toggle", "TextField", "SearchField", "TokenField", "TimePicker", "ColorPicker",
        "Slider", "StepSlider", "Segments", "Progress", "RadialProgress", "InfiniteProgress", "Spinner",
        "ScrollView", "Pager", "List", "LazyGrid", "HList", "Grid", "Wrap", "ViewThatFits",
        "PieChart", "Chart", "ChartPreview", "ChartLegend", "Waveform", "VoiceBlob", "FireTimer", "StoryRing"
    ]

    public static let foregroundViews: [String] = ["Scene3D", "Particles"]

    public static let widgetViews: [String] = ["Scene3D", "Particles"]

    public static let overlayViews: [String] = [
        "VStack", "HStack", "ZStack", "Group", "Spacer", "Text", "Image", "Rectangle", "Circle", "Button",
        "Grid", "Wrap", "Waveform", "VoiceBlob", "Scene3D", "Particles"
    ]

    public static let surfaces: [String] = [".glass(…)", ".glassGroup(spacing:)", ".backdrop(material:)"]

    public static let materials: [String] = ["glass", "window", "light", "dark", "ultraDark", "hudWindow", "titlebar", "menu"]

    public static let nativeControls: Set<NodeKind> = [.toggle, .stepSlider]

    public static let maximumSurfaces = 16

    public static func allowedViews(_ profile: Profile) -> [String] {
        switch profile {
        case .plugin: return views + foregroundViews
        case .pluginBackground: return views
        case .widget: return views + widgetViews
        case .overlay: return overlayViews
        }
    }

    public static func kinds(_ profile: Profile) -> Set<NodeKind> {
        var kinds: Set<NodeKind> = [.conditional, .forEach, .bind]
        for name in allowedViews(profile) {
            if let kind = NodeKind.named(name) { kinds.insert(kind) }
        }
        return kinds
    }

    public static let blocked: [Blocked] = [
        Blocked(name: "Media", kinds: [.media], props: [], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it plays account photos and videos through the app's media players, which reaches host data"),
        Blocked(name: "CodeField", kinds: [.codeField], props: [], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it imitates Telegram's sign-in code entry, a phishing risk; use TextField"),
        Blocked(name: "Svg", kinds: [.svg], props: [.svg], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "compiled vector paths are not bounded by the add-on budget; use SF Symbols or package images"),
        Blocked(name: "Scene3D", kinds: [.scene3D], props: [], profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: "Particles", kinds: [.particles], props: [.particles], profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: ".shader", kinds: [], props: [.shader], profiles: [.plugin, .pluginBackground, .widget],
                reason: "shaders are only available in screen overlays, which use the built-in shaders under a GPU time budget"),
        Blocked(name: "Physics", kinds: [], props: [.physics], profiles: [.pluginBackground],
                reason: "background entries have no visible view"),
        Blocked(name: "Physics", kinds: [], props: [.physics], profiles: [.overlay],
                reason: "screen overlays stay on screen for long; physics runs as one-shot effects in add-on pages, panels and tabs, and continuously only in message widgets, which pause off screen"),
        Blocked(name: "Sprite and Tilemap", kinds: [], props: [.game], profiles: [.pluginBackground, .overlay],
                reason: "game art runs a continuous game clock; it is only available in message widgets and in continuous Physics in add-on pages"),
        Blocked(name: ".rasterize", kinds: [], props: [.rasterize], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "bitmaps of any size can exhaust memory"),
        Blocked(name: ".replicate", kinds: [], props: [.replicate], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "replicated layers multiply past the view budget"),
        Blocked(name: ".onDrop", kinds: [], props: [.onDrop, .onDropHover], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "it would receive files and text dragged from Telegram and other apps"),
        Blocked(name: "markdown and rich text", kinds: [], props: [.markdown, .rich], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "links and mentions in rich text open app destinations without the link allowlist"),
        Blocked(name: ".mask(content)", kinds: [], props: [.maskContent], profiles: [.plugin, .pluginBackground, .widget, .overlay],
                reason: "view masks are not reviewed for add-ons yet"),
        Blocked(name: "sound", kinds: [], props: [.sound, .audio], profiles: [.widget, .overlay],
                reason: "message widgets and screen overlays play no sound")
    ]

    public static var effectsGuide: String { LoomSandboxEffects.guide }

    public static var surfaceGuide: String {
        "Glass and materials: .glass(radius:, tint:, tintAlpha:, appearance:, interactive:), .glassGroup(spacing:) around several glass views, .backdrop(material:) with \(materials.dropFirst().joined(separator: ", ")); at most \(maximumSurfaces) per document, not inside for loops or lists. Toggle, StepSlider and glass use the app's native controls."
    }

    public static func notAllowed(_ profile: Profile) -> String {
        blocked.filter { $0.profiles.contains(profile) }.map { "\($0.name) (\($0.reason))" }.joined(separator: "; ")
    }

    public static func deniedProps(_ profile: Profile) -> Set<PropKey> {
        var props: Set<PropKey> = []
        for entry in blocked where entry.profiles.contains(profile) { props.formUnion(entry.props) }
        return props
    }

    public static func violation(_ document: Document, profile: Profile) -> String? {
        let allowed = kinds(profile)
        let denied = deniedProps(profile)
        for node in document.nodes {
            if !allowed.contains(node.kind) { return message(kind: node.kind, profile: profile) }
            for prop in node.props where denied.contains(prop.key) { return message(prop: prop.key, profile: profile) }
        }
        if profile == .plugin, let effects = LoomSandboxEffects.violation(document) { return effects }
        return surfaceViolation(document, profile: profile)
    }

    public static func surfaceViolation(_ document: Document, profile: Profile) -> String? {
        var count = 0
        for node in document.nodes where carriesSurface(node) {
            for prop in node.props where prop.key == .backdrop && !namesMaterial(prop.value, document) {
                return "Raw backdrop filters are one of the unsupported views in \(audience(profile)); use .glass(…) or .backdrop(material:) with \(materials.dropFirst().joined(separator: ", "))"
            }
            count += 1
        }
        guard count > 0 else { return nil }
        guard count <= maximumSurfaces else {
            return "Glass and material backgrounds are limited to \(maximumSurfaces) views per document"
        }
        var pending: [Int32] = []
        for node in document.nodes where node.kind == .forEach || node.kind == .list || node.kind == .hlist {
            pending.append(contentsOf: node.children)
        }
        var seen = Set<Int32>()
        while let index = pending.popLast() {
            guard document.nodes.indices.contains(Int(index)), seen.insert(index).inserted else { continue }
            let node = document.nodes[Int(index)]
            if carriesSurface(node) {
                return "Glass and material backgrounds can't repeat inside for loops or lists; put one behind the whole list"
            }
            pending.append(contentsOf: node.children)
        }
        return nil
    }

    static func carriesSurface(_ node: Node) -> Bool {
        node.props.contains { $0.key == .backdrop }
    }

    static func namesMaterial(_ value: PropValue, _ document: Document) -> Bool {
        switch value {
        case let .constant(.record(fields)):
            return fields["material"] != nil
        case let .expr(index):
            guard document.exprs.indices.contains(Int(index)), case let .makeRecord(shape)? = document.exprs[Int(index)].code.last else { return false }
            return shape.keys.contains("material")
        default:
            return false
        }
    }

    static func message(kind: NodeKind, profile: Profile) -> String {
        if let entry = blocked.first(where: { $0.kinds.contains(kind) && $0.profiles.contains(profile) }) {
            return "\(entry.name) is one of the unsupported views in \(audience(profile)): \(entry.reason)"
        }
        return "\(name(kind)) is one of the unsupported views in \(audience(profile)); use \(allowedViews(profile).joined(separator: ", "))"
    }

    static func message(prop: PropKey, profile: Profile) -> String {
        if let entry = blocked.first(where: { $0.props.contains(prop) && $0.profiles.contains(profile) }) {
            return "\(entry.name) is one of the unsupported views in \(audience(profile)): \(entry.reason)"
        }
        return ".\(prop) is one of the unsupported views in \(audience(profile))"
    }

    static func audience(_ profile: Profile) -> String {
        switch profile {
        case .plugin: return "add-ons"
        case .pluginBackground: return "background add-on entries"
        case .widget: return "message widgets"
        case .overlay: return "screen overlays"
        }
    }

    static func name(_ kind: NodeKind) -> String {
        var candidates = views
        candidates.append(contentsOf: widgetViews)
        candidates.append(contentsOf: blocked.map(\.name))
        for candidate in candidates where NodeKind.named(candidate) == kind { return candidate }
        return String(describing: kind)
    }
}
