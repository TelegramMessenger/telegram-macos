import Cocoa
import TGUIKit
import ColorPalette
import InputDataUI
import TelegramTheme
import TelegramContext
import WallpaperUI
import LoomCore
import LoomUI
import LoomTelegram

struct CustomAccentColorScreen {
    let libraries: LoomLibraries
    let media: LoomNativeControlFactory
    let measure: LoomNativeControlMeasure
    let session: CustomAccentColorSession
}

enum CustomAccentColorLoomLibrary {
    static func make(context: any AccountContextProtocol, presentation: TelegramPresentationTheme = theme, updateColor: @escaping (PaletteAccentColor) -> Void) -> CustomAccentColorScreen {
        let session = CustomAccentColorSession(context: context, presentation: presentation, updateColor: updateColor)
        let libraries = LoomLibraries([LoomTelegramLibraries.customAccentColor])
        libraries.implementSource("customAccentColor.state") { _, _, update in
            session.observer = update
            update(session.record())
            return { [weak session] in session?.observer = nil }
        }
        libraries.implementAction("customAccentColor.select") { args, _ in
            session.select(args.first?.asInt ?? 0)
        }
        libraries.implementAction("customAccentColor.pick") { args, _ in
            session.pick(hex: args.first?.asString ?? "")
        }
        libraries.implementAction("customAccentColor.swatch") { args, _ in
            session.swatch(args.first?.asInt ?? 0)
        }
        libraries.implementAction("customAccentColor.add") { _, _ in
            session.add()
        }
        libraries.implementAction("customAccentColor.remove") { _, _ in
            session.remove()
        }
        libraries.implementAction("customAccentColor.save") { _, _ in
            session.save()
        }
        return CustomAccentColorScreen(libraries: libraries, media: session.preview.media, measure: session.preview.measure, session: session)
    }
}

final class CustomAccentColorSession {
    let preview: AppearancePreviewRows
    private let updateColor: (PaletteAccentColor) -> Void
    private let showsMessages: Bool
    private let backdrop: String
    private(set) var presentation: TelegramPresentationTheme
    fileprivate private(set) var mode: WallpaperColorSelectMode
    weak var modal: LoomModalController?
    private var selected = 0
    private var revision = 0
    var observer: ((Value) -> Void)?

    init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, updateColor: @escaping (PaletteAccentColor) -> Void) {
        self.presentation = presentation
        self.updateColor = updateColor
        self.showsMessages = presentation.bubbled && System.supportsTransparentFontDrawing
        self.backdrop = AppAppearanceLoomLibrary.hex(presentation.colors.chatBackground)
        self.mode = .single(presentation.colors.accent)
        self.preview = AppearancePreviewRows(context: context, sampleAuthor: true)
        self.preview.update(presentation: presentation)
    }

    func record() -> Value {
        .record([
            "ready": .bool(true),
            "bubbled": .bool(presentation.bubbled),
            "messages": .bool(showsMessages),
            "selected": .int(selected),
            "revision": .string("\(revision)"),
            "backdrop": .string(backdrop),
            "colors": .list(mode.colors.map { .string($0.rgbHexString) }),
            "index": .int(selectedIndex),
            "color": .string(selectedColor.rgbHexString),
        ])
    }

    private var selectedIndex: Int {
        switch mode {
        case .single:
            return 0
        case let .gradient(colors, selected, _):
            return max(0, min(selected, colors.count - 1))
        }
    }

    private var selectedColor: NSColor {
        mode.colors[selectedIndex]
    }

    private func publish() {
        revision += 1
        observer?(record())
    }

    func select(_ index: Int) {
        guard index == 0 || (index == 1 && showsMessages), index != selected else { return }
        selected = index
        if index == 1 {
            mode = .gradient(presentation.colors.bubbleBackground_outgoing, 0, nil)
        } else {
            mode = .single(presentation.colors.accent)
        }
        publish()
    }

    func pick(_ mode: WallpaperColorSelectMode) {
        let accent: PaletteAccentColor
        switch mode {
        case let .single(color):
            accent = PaletteAccentColor(color, presentation.colors.bubbleBackground_outgoing)
        case let .gradient(colors, _, _):
            accent = PaletteAccentColor(presentation.colors.accent, colors)
        }
        let colors = presentation.colors.withoutAccentColor().withAccentColor(accent, disableTint: false)
        presentation = presentation.withUpdatedColors(colors)
        self.mode = mode
        preview.update(presentation: presentation)
        modal?.updateLocalizationAndTheme(theme: presentation)
        publish()
    }

    func pick(hex: String) {
        guard let color = NSColor(hexString: hex) else { return }
        pick(mode.withUpdatedColor(color))
    }

    func swatch(_ index: Int) {
        guard index >= 0, index < mode.colors.count else { return }
        pick(mode.withUpdatedIndex(index))
    }

    func add() {
        guard mode.colors.count < 4 else { return }
        pick(mode.withAddedColor(selectedColor, at: selectedIndex))
    }

    func remove() {
        pick(mode.withRemovedColor(selectedIndex))
    }

    func save() {
        updateColor(PaletteAccentColor(presentation.colors.accent, presentation.colors.bubbleBackground_outgoing))
    }
}
