import Foundation
import PlatformServices
import TelegramCore
import LottiePlayer
import TelegramContext
import TelegramTheme
import LoomUI
import AppAnalytics
import InputDataUI
import LoomApp

public final class ReactionsWindowController {
    static let motionSource = LoomScreenSource.bundled(id: "entertainment.reactions.popup", bundle: .module)
    private static var motion: Rules? { (try? motionSource.bundledDocument()).map { Rules(document: $0, libraries: .standard, trust: .app) } }
    static let revealDuration = motion?.value(of: "duration")?.asFiniteDouble ?? 0
    private let emojies: LoomScreenController?
    private let emojiPanel: EmojiesPanel
    private let name: String, moveTop: Bool
    private let analyticsScreen: AnalyticsScreen?

    public init<Context: AccountContextProtocol>(_ context: Context, peerId: EnginePeer.Id, selectedItems: [EmojiesSectionRowItem.SelectedItem], react: @escaping(StickerPackItem, CGRect?)->Void, reactLarge: ((StickerPackItem, CGRect?)->Void)? = nil, onClose:(()->Void)? = nil, presentation: TelegramPresentationTheme = theme, name: String = "", moveTop: Bool = false, mode: EmojiesControllerMode = .reactions, parentWindow: HandlerWindow? = nil, orderedTags: [RecentReactionItem]? = nil) {
        let emojiPanel = EmojiesPanel(selectedItems: selectedItems)
        emojiPanel.parentWindow = parentWindow ?? context.window
        (self.name, self.moveTop, self.emojiPanel) = (name, moveTop, emojiPanel)
        let args: [Value] = [.string(mode.rawValue), .bool(context.peerId == peerId), .bool(LoomScreens.supportsPanelGlass), .bool(System.blurEnabled)]
        let configuration = try? LoomRecordFields(Self.motion?.run("configure", args, reading: "configuration"))
        let material = configuration?["material"]?.asString ?? ""
        self.emojies = configuration?["mode"]?.asString.flatMap(EmojiesControllerMode.init(rawValue:)).flatMap { pickerMode in
            LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(pickerMode.rawValue), "popupMaterial": .string(material)], native: ["panel": emojiPanel, "presentation": presentation as Any, "orderedTags": orderedTags as Any], onClose: onClose) as? LoomScreenController
        }
        self.analyticsScreen = configuration?["analytics"]?.asString.flatMap(AnalyticsScreen.init(rawValue:))
        guard let screen = emojies else {
            onClose?()
            return
        }
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        screen.loadViewIfNeeded()
        interactions.sendAnimatedEmoji = { [weak screen] sticker, _, _, _, fromRect in
            react(sticker, fromRect)
            screen?.leave()
        }
        if let reactLarge {
            interactions.sendLargeReaction = { [weak screen] sticker, fromRect in
                reactLarge(sticker, fromRect)
                screen?.leave()
            }
        }
        if let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) {
            emojiPanel.update(with: interactions, chatInteraction: chatInteraction)
        }
        emojiPanel.closeCurrent = { [weak screen] in screen?.leave() }
    }

    public func show(_ source: StickerFrameSource, animated _: Bool = true) {
        let anchor = source.view as? PlatformHost, menu = anchor.flatMap { LoomAppMenu.presenter(for: $0) }
        func retireStrip() {
            menu?.close()
            source.revealDidStart()
        }
        guard let screen = emojies else { return retireStrip() }
        screen.onEvent = { [weak screen, emojiPanel] event, args in
            guard event == "panelReady", args.count == 2, let screen, let motion: LoomEmbeddedScreen = screen.hostObject("panelMotion") else { return }
            screen.onEvent = nil
            let sources = args[0].isTruthy ? source.collect() : []
            retireStrip()
            screen.view.layoutSubtreeIfNeeded()
            screen.platformView?.updateNow()
            let carried: [String: ReactionCarry] = sources.isEmpty ? [:] : emojiPanel.carryReactions?(sources) ?? [:]
            if !carried.isEmpty, motion.handle("carry", [.list(carried.map { id, carry in
                ["id": .string(id), "start": LoomScreens.panelRect(carry.start), "end": LoomScreens.panelRect(carry.end)]
            })]) {
                for (id, carry) in carried {
                    motion.platformView.playKeyframes(of: "carry." + id, onto: carry.layer) { [weak layer = carry.layer] in layer?.removeKeyframes() }
                }
            }
            source.view.removeFromSuperview()
            guard !carried.isEmpty || args[1].isTruthy else { return }
            screen.handle("playAppearance", [carried.isEmpty ? .null : .record(carried.mapValues { _ in .bool(true) }), args[1]])
        }
        let state: [String: Value] = ["rowY": source.rowY.map { .double($0) } ?? .null, "moveTop": .bool(moveTop), "material": screen.slotValue("popupMaterial") ?? .null]
        guard LoomScreens.panel(screen, from: anchor, parent: emojiPanel.parentWindow, named: name,
                                document: Self.motionSource, state: state) else { return retireStrip() }
        if let analyticsScreen { Analytics.shared.screens.showStandalone(analyticsScreen, owner: screen) }
    }
}
