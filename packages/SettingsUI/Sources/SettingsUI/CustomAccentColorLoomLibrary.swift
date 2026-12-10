import Cocoa
import TGUIKit
import ColorPalette
import InputDataUI
import TelegramTheme
import TelegramContext
import LoomCore
import LoomUI
import LoomTelegram

enum CustomAccentColorMode: Equatable {
    case single(NSColor)
    case gradient([NSColor], Int, Int32?)

    var colors: [NSColor] {
        switch self {
        case let .single(color):
            return [color]
        case let .gradient(colors, _, _):
            return colors
        }
    }

    var index: Int {
        switch self {
        case .single:
            return 0
        case let .gradient(_, index, _):
            return index
        }
    }

    func withRemovedColor(_ index: Int) -> CustomAccentColorMode {
        switch self {
        case .single:
            return self
        case let .gradient(colors, selected, rotation):
            var colors = colors
            if colors.count == 1 {
                return .gradient(colors, 0, rotation)
            }
            colors.remove(at: index)
            return .gradient(colors, min(selected, colors.count - 1), rotation)
        }
    }

    func withAddedColor(_ color: NSColor, at index: Int) -> CustomAccentColorMode {
        switch self {
        case let .single(current):
            return .gradient([current, color], 1, nil)
        case let .gradient(colors, _, rotation):
            var colors = colors
            colors.insert(color, at: index)
            return .gradient(colors, index + 1, rotation)
        }
    }

    func withUpdatedColor(_ color: NSColor) -> CustomAccentColorMode {
        switch self {
        case .single:
            return .single(color)
        case let .gradient(colors, index, rotation):
            var colors = colors
            colors[index] = color
            return .gradient(colors, index, rotation)
        }
    }

    func withUpdatedIndex(_ index: Int) -> CustomAccentColorMode {
        switch self {
        case let .single(current):
            return .single(current)
        case let .gradient(colors, _, rotation):
            return .gradient(colors, index, rotation)
        }
    }
}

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
    private let supportsTransparentFontDrawing: Bool
    private let backdrop: UInt32
    private(set) var presentation: TelegramPresentationTheme
    fileprivate private(set) var mode: CustomAccentColorMode
    weak var modal: LoomModalController?
    private var selected = 0
    private var revision = 0
    var observer: ((Value) -> Void)?

    init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, updateColor: @escaping (PaletteAccentColor) -> Void) {
        self.presentation = presentation
        self.updateColor = updateColor
        self.supportsTransparentFontDrawing = System.supportsTransparentFontDrawing
        self.backdrop = presentation.colors.chatBackground.argb
        self.mode = .single(presentation.colors.accent)
        self.preview = AppearancePreviewRows(context: context, sampleAuthor: true)
        self.preview.update(presentation: presentation)
    }

    func record() -> Value {
        .record([
            "ready": .bool(true),
            "bubbled": .bool(presentation.bubbled),
            "supportsTransparentFontDrawing": .bool(supportsTransparentFontDrawing),
            "selected": .int(selected),
            "revision": .int(revision),
            "backdrop": .int(Int(backdrop)),
            "colors": .list(mode.colors.map { color in
                let rgb = color.usingColorSpaceName(.deviceRGB)!
                return .list([.double(Double(rgb.redComponent)), .double(Double(rgb.greenComponent)), .double(Double(rgb.blueComponent))])
            }),
            "index": .int(mode.index),
        ])
    }

    private var selectedIndex: Int {
        max(0, min(mode.index, mode.colors.count - 1))
    }

    private var selectedColor: NSColor {
        mode.colors[selectedIndex]
    }

    private func publish() {
        revision += 1
        observer?(record())
    }

    func select(_ index: Int) {
        guard index == 0 || (index == 1 && presentation.bubbled && supportsTransparentFontDrawing), index != selected else { return }
        selected = index
        if index == 1 {
            mode = .gradient(presentation.colors.bubbleBackground_outgoing, 0, nil)
        } else {
            mode = .single(presentation.colors.accent)
        }
        publish()
    }

    func pick(_ mode: CustomAccentColorMode) {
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
