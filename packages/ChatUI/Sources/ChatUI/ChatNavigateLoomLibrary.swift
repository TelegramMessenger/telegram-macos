import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

enum ChatNavigateLoom {
    static func attach(_ scroller: ChatNavigationScroller, chatInteraction: ChatInteraction, environment: LoomUIEnvironment? = nil) {
        guard let environment = environment ?? ChatHeaderLoomPanels.environment(chatInteraction) else { return }
        scroller.attachLoom(environment: environment)
    }

    static func badgeSize(_ text: String) -> (badge: NSSize, x: CGFloat) {
        let layout = TextNode.layoutText(maybeNode: nil, .initialize(string: text, color: .white, font: .bold(.small)), nil, 1, .middle, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
        let size = NSMakeSize(layout.0.size.width + 8, layout.0.size.height + 7)
        let badge = NSMakeSize(max(size.height, size.width), size.height)
        return (badge, floorToScreenPixels(System.backingScale, (64 - badge.width) / 2))
    }
}

final class ChatNavigateLoomContent {
    let screen: LoomEmbeddedScreen
    private let images = ChatHeaderClusterImages()
    private var rendered = false

    init?(environment: LoomUIEnvironment, frame: NSRect, icon: CGImage, active: CGImage, pressed: Bool, count: Int32) {
        let record = Self.record(icon: icon, active: active, pressed: pressed, count: count, images: images)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.navigate", bundle: .module),
            environment: environment,
            account: nil,
            frame: frame,
            state: ["panel": record],
            images: images,
            prefetchImages: false,
            rendersInitially: false
        ) else { return nil }
        self.screen = screen
        screen.view.autoresizingMask = [.width, .height]
    }

    func update(icon: CGImage, active: CGImage, pressed: Bool, count: Int32) {
        screen.view.runtime.set("panel", Self.record(icon: icon, active: active, pressed: pressed, count: count, images: images))
    }

    private static func record(icon: CGImage, active: CGImage, pressed: Bool, count: Int32, images: ChatHeaderClusterImages) -> Value {
        let names = images.names([
            ChatHeaderClusterButton(id: "icon", image: icon, label: "", value: ""),
            ChatHeaderClusterButton(id: "active", image: active, label: "", value: ""),
        ])
        let badge = count > 0 ? Int(count).prettyNumber : ""
        let size = badge.isEmpty ? (badge: NSSize.zero, x: CGFloat(0)) : ChatNavigateLoom.badgeSize(badge)
        return .record([
            "icon": .string(names[0]),
            "active": .string(names[1]),
            "pressed": .bool(pressed),
            "w": .double(Double(icon.backingSize.width)),
            "h": .double(Double(icon.backingSize.height)),
            "badge": .string(badge),
            "badgeWidth": .double(Double(size.badge.width)),
            "badgeHeight": .double(Double(size.badge.height)),
            "badgeX": .double(Double(size.x)),
        ])
    }

    func renderIfNeeded() {
        guard !rendered else { return }
        rendered = true
        if screen.view.hasPendingUpdate {
            screen.view.updateNow()
        }
    }
}
