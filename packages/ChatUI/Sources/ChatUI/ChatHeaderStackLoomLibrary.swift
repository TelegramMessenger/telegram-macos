import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

struct ChatHeaderStackRegion: Equatable {
    let id: String
    let glassFrame: NSRect
    let fadesOut: Bool

    init(id: String, frame: NSRect, glassInset: CGFloat = 0, fadesOut: Bool = false) {
        self.id = id
        var glassFrame = frame
        glassFrame.origin.x += glassInset
        glassFrame.size.width = max(0, glassFrame.width - glassInset * 2)
        self.glassFrame = glassFrame
        self.fadesOut = fadesOut
    }
}

enum ChatHeaderStackLoom {
    static let glassOrder = ["cluster", "pill", "back", "panels", "pinned"]
    static let panelsGlassInset: CGFloat = 1
    static let tintAlpha: CGFloat = 0.4
    static let exitFade = "|fade/0.2"
    static let springCurve = "cubic-bezier(0.5, 1.1333333, 1, 1)"

    static func ordered(_ regions: [ChatHeaderStackRegion]) -> [ChatHeaderStackRegion] {
        regions.sorted { lhs, rhs in
            (glassOrder.firstIndex(of: lhs.id) ?? glassOrder.count) < (glassOrder.firstIndex(of: rhs.id) ?? glassOrder.count)
        }
    }

    static func tint(_ presentation: TelegramPresentationTheme) -> Value {
        let color = presentation.colors.background.withAlphaComponent(tintAlpha).usingColorSpace(.sRGB) ?? presentation.colors.background.withAlphaComponent(tintAlpha)
        return .list([.double(Double(color.redComponent)), .double(Double(color.greenComponent)), .double(Double(color.blueComponent)), .double(Double(color.alphaComponent))])
    }

    static func appearance(_ presentation: TelegramPresentationTheme, global: TelegramPresentationTheme) -> String {
        guard presentation !== global else { return "" }
        return presentation.colors.isDark ? "dark" : "light"
    }

    static func motion(_ transition: ContainedViewLayoutTransition) -> ChatHeaderLoomMotion {
        if case let .animated(duration, .spring) = transition {
            return ChatHeaderLoomMotion(duration: duration, curve: springCurve)
        }
        return ChatHeaderLoomMotion(transition)
    }

    static func record(_ regions: [ChatHeaderStackRegion], height: CGFloat, glass: Bool, tint: Value, appearance: String, motion: ChatHeaderLoomMotion) -> Value {
        let items: [Value] = ordered(regions).map { region in
            .record([
                "id": .string(region.id),
                "gx": .double(Double(region.glassFrame.minX)),
                "gy": .double(Double(region.glassFrame.minY)),
                "gw": .double(Double(region.glassFrame.width)),
                "gh": .double(Double(region.glassFrame.height)),
                "exit": .string(region.fadesOut ? exitFade : ""),
            ])
        }
        return .record([
            "height": .double(Double(height)),
            "glass": .bool(glass),
            "tint": tint,
            "appearance": .string(appearance),
            "duration": .double(motion.duration),
            "curve": .string(motion.curve),
            "regions": .list(items),
        ])
    }
}
