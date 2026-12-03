import AppKit
import TGUIKit
import InputDataUI
import LoomCore

final class ScreenSide {
    let controller: ViewController
    let content: ViewController
    let update: () -> Void
    let applied: () -> Bool
    let ready: () -> Bool
    let beforeMemory: (() -> Bool)?
    var scrollBy: ((CGFloat) -> Bool)?
    var usesNavigation = false
    var navigationFactory: ((Window) -> MajorNavigationController)?
    var navigation: MajorNavigationController?
    var prepareShot: ((Window) -> Bool)?

    init(controller: ViewController, content: ViewController, update: @escaping () -> Void, applied: @escaping () -> Bool = { true }, ready: (() -> Bool)? = nil, beforeMemory: (() -> Bool)? = nil) {
        self.controller = controller
        self.content = content
        self.update = update
        self.applied = applied
        self.ready = ready ?? ScreenSide.contentShown(content)
        self.beforeMemory = beforeMemory
    }

    static func contentShown(_ content: ViewController) -> () -> Bool {
        if let screen = content as? LoomScreenController {
            return { [weak screen] in
                guard let screen else { return true }
                return screen.didSetReady && screen.loomView?.hasPendingUpdate != true
            }
        }
        return { true }
    }
}

struct ScreenScene {
    let name: String
    let summary: String
    let variants: [String]
    let windowSize: NSSize
    var legacy: ((String) -> ScreenSide)? = nil
    let loom: (String) -> ScreenSide
    var prepare: () -> Void = {}
    var prebuild: (_ side: String, _ variant: String, _ windows: [Window]) -> Bool = { _, _, _ in false }
}

enum Scenes {
    static let all: [ScreenScene] = [
        ProfileMusicScene.scene,
        ChatListMainScene.scene,
        ChatListMainScene.scrollScene,
        ChatListMainScene.compactScene,
        ChatListMainScene.pageScene,
        ChatHistoryScene.scrollScene,
        ChatHistoryScene.updateScene,
        ChannelEventLogScene.scene,
        NavChromeScene.barButtons,
        NavChromeScene.sections,
    ] + GiftGridScene.scenes + [
        ChatBubblesScene.scene,
        SavedRowsScene.scene,
        ForumSidebarScene.scene,
    ]

    static func named(_ name: String) -> ScreenScene? {
        all.first { $0.name == name }
    }
}

extension ScreenSide {
    static func loom(_ controller: ViewController?, update: @escaping (LoomScreenController) -> Void) -> ScreenSide {
        guard let controller = controller else {
            fatalError("LoomScreens.make returned nil")
        }
        let screen = (controller as? LoomModalController)?.screen ?? (controller as? LoomScreenController)
        guard let screen = screen else {
            fatalError("not a Loom screen controller: \(type(of: controller))")
        }
        return ScreenSide(controller: controller, content: screen, update: { [weak screen] in
            guard let screen = screen else { return }
            update(screen)
        }, applied: { [weak screen] in
            screen?.loomView?.hasPendingUpdate != true
        })
    }
}
