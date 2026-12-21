import Cocoa
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import TelegramTheme
import LoomCore
import LoomUI

public final class ChatInputRootGlassLoomHost {
    public enum Slot: Int, CaseIterable {
        case attach, text, voice, botMenu, keyboard

        public var id: String { "glass.\(self)" }
    }

    public typealias Motion = ChatInputDocumentMotion

    private weak var document: ChatInputDocumentHost?
    private(set) var members: Value = .list([])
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

    public static func tint(_ chatTheme: TelegramPresentationTheme) -> Value { tintValue(chatTheme.colors.background.withAlphaComponent(0.4)) }

    public static func tintValue(_ color: NSColor) -> Value {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return [loomD(rgb.redComponent), loomD(rgb.greenComponent), loomD(rgb.blueComponent), loomD(rgb.alphaComponent)]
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
        guard let list = members.asList, list.indices.contains(slot.rawValue), case let .record(entry) = list[slot.rawValue] else { return false }
        return entry["on"] == .bool(true)
    }

    func apply(_ event: String, _ input: Value) {
        let plan = ChatInputRootPlanner.shared.resolve("composerGlass", [members, .string(event), input], document: document)
        if let seed = plan["seed"], seed != .null { push(seed, animated: false, flushImmediately: true) }
        if let next = plan["members"] { push(next, animated: plan["animated"] == .bool(true), flushImmediately: event == "start") }
    }

    func start(_ frames: [Slot: NSRect]) {
        for slot in frames.keys { stopAnimations(slot) }
        apply("start", .list(Slot.allCases.map { frames[$0].map(ChatInputRootPlanner.rectValue) ?? .null }))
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

    public func press(_ slot: Slot, transform: CATransform3D?, motion: LoomGlassPressMotion) {
        guard isVisible(slot) else { return }
        if slot == .attach { document?.pressContent(roles: ["attach", "ai"], transform: transform, motion: motion) }
        presenter?.pressGlass(id: slot.id, transform: transform, motion: motion)
    }

    public func visibleFrame(_ slot: Slot, in view: NSView) -> NSRect? {
        guard let presenter = self.presenter else { return nil }
        guard isVisible(slot), mergesGlass, presenter.isGlassGrouped(id: slot.id), let rect = presenter.hostedGlassFrame(id: slot.id) else { return nil }
        return view.convert(rect, from: presenter)
    }

    public var mergesGlass: Bool {
        if let presenter, let group = presenter.hostedGlassGroup(id: Slot.text.id)?.view as? PlatformGlassGroup {
            return group.mergesGhosts
        }
        return Platform.current.glass.enabled
    }

    private func push(_ values: Value, animated: Bool, flushImmediately: Bool = false) {
        guard values != members else { return }
        members = values
        inCATransaction(animated: animated) { document?.glassChanged(immediate: flushImmediately) }
    }
}
