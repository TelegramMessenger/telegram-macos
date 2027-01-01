import Foundation
import PlatformServices; import Colors; import FoundationUtils
import TelegramTheme
import InputDataUI
import LoomApp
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

    func start() { document?.glassChanged(immediate: true) }

    var visibleFrames: Value {
        guard let document, visibleFrame(.text, in: document.view) != nil else { return .null }
        return .list([Slot.attach, .text, .voice].map { slot in
            visibleFrame(slot, in: document.view).map { ChatInputRootPlanner.rectValue(document.canvasRect(forComposer: $0)) } ?? .null
        })
    }

    func textShape() -> (rect: CGRect, radius: CGFloat)? {
        guard let document, document.view.window != nil, let rect = visibleFrame(.text, in: document.view), rect.width > 0 else { return nil }
        return (rect, min(20, rect.height / 2))
    }

    public func visibleFrame(_ slot: Slot, in view: PlatformHost) -> NSRect? {
        guard let page = document?.view, isVisible(slot), mergesGlass, let rect = page.pageRect(id: slot.id) else { return nil }
        return view.rect(rect, fromHost: page)
    }

    public var mergesGlass: Bool { Platform.current.glass.enabled }
}
