import Foundation
import PlatformServices; import Colors; import FoundationUtils
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

public final class ChatInputRootGlassLoomHost {
    public enum Slot: String, CaseIterable {
        case attach, text, voice, botMenu, keyboard

        public var id: String { "glass." + rawValue }
    }

    private weak var document: ChatInputDocumentHost?
    private(set) var tint: Value
    private(set) var appearance: String
    public init(chatTheme: TelegramPresentationTheme) {
        tint = Self.tint(chatTheme)
        appearance = Self.appearance(chatTheme)
    }

    public func attach(to document: ChatInputDocumentHost) {
        self.document = document
        document.rootGlass = self
        document.scheduleSync()
    }

    public static func tint(_ chatTheme: TelegramPresentationTheme) -> Value { tintValue(chatTheme.colors.background.withAlphaComponent(0.4).cgColor) }

    public static func tintValue(_ color: LoomColor) -> Value {
        let rgb = PlatformColor(color).sRGB
        return .list([rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { loomD($0) })
    }

    public static func appearance(_ chatTheme: TelegramPresentationTheme) -> String {
        if chatTheme.colors.isDark == theme.colors.isDark { return "" }
        return chatTheme.colors.isDark ? "dark" : "light"
    }

    public func update(chatTheme: TelegramPresentationTheme) {
        let nextTint = Self.tint(chatTheme), nextAppearance = Self.appearance(chatTheme)
        guard nextTint != tint || nextAppearance != appearance else { return }
        tint = nextTint
        appearance = nextAppearance
        document?.glassChanged(immediate: false)
    }

    private func isVisible(_ slot: Slot) -> Bool {
        guard let list = document?.planningRuntime.value(of: "glassRoot")?.asList, let index = Slot.allCases.firstIndex(of: slot), list.indices.contains(index), case let .record(entry) = list[index] else { return false }
        return entry["on"] == .bool(true)
    }

    func apply(_ event: String, _ input: Value) {
        guard let document else { return }
        document.planningRuntime.handle("composerGlass", [.string(event), input])
        document.glassChanged(immediate: false)
    }

    func start() {
        stopAnimations()
        document?.glassChanged(immediate: true)
    }

    var visibleFrames: Value {
        guard let document, visibleFrame(.text, in: document.view) != nil else { return .null }
        return .list([Slot.attach, .text, .voice].map { slot in
            visibleFrame(slot, in: document.view).map { ChatInputRootPlanner.rectValue(document.composerRect(forCanvas: $0)) } ?? .null
        })
    }

    public func stopAnimations() { for slot in Slot.allCases { stopAnimations(slot) } }

    private var presenter: LoomView? { document?.view }

    private func stopAnimations(_ slot: Slot) {
        guard let presenter = self.presenter else { return }
        presenter.removeLayerAnimations(id: slot.id)
        let ghost = presenter.hostedGlassView(id: slot.id) as? PlatformGlassSurface
        ghost?.stopAnimations()
    }

    func textShape(in view: LoomView) -> (rect: CGRect, radius: CGFloat)? {
        guard isVisible(.text), let presenter,
              let ghost = presenter.hostedGlassView(id: Slot.text.id),
              let surface = ghost as? PlatformGlassSurface, !ghost.isHidden, ghost.frame.width > 0, ghost.window != nil else { return nil }
        return (view.convert(ghost.bounds, from: ghost), surface.cornerRadius)
    }

    func press(_ slot: Slot, transform: GlassTransform?, motion: LoomGlassPressMotion) {
        guard isVisible(slot) else { return }
        if slot == .attach { document?.pressContent(roles: ["attach", "ai"], transform: transform, motion: motion) }
        if slot == .voice { document?.pressContent(roles: ["send"], transform: transform, motion: motion) }
        presenter?.pressGlass(id: slot.id, transform: transform, motion: motion)
    }

    public func visibleFrame(_ slot: Slot, in view: PlatformHost) -> NSRect? {
        guard let presenter = self.presenter else { return nil }
        guard isVisible(slot), mergesGlass, presenter.isGlassGrouped(id: slot.id), let rect = presenter.hostedGlassFrame(id: slot.id) else { return nil }
        return view.rect(rect, fromHost: presenter)
    }

    public var mergesGlass: Bool {
        if let presenter, let group = presenter.hostedGlassGroup(id: Slot.text.id)?.view as? PlatformGlassGroup {
            return group.mergesGhosts
        }
        return Platform.current.glass.enabled
    }
}
