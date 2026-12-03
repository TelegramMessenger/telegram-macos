import Cocoa
import Localization
import LoomCore
import TelegramTheme
import TGUIKit

final class ChatUnsupportedWarningLayouts {
    private struct Entry {
        let width: CGFloat
        weak var presentation: TelegramPresentationTheme?
        weak var language: TelegramLocalization?
        weak var fonts: ThemeFonts?
        let layout: ChatUnsupportedPapercutLayout
    }

    private let lock = NSLock()
    private var cached: [Bool: Entry] = [:]

    func layout(width: CGFloat, presentation: TelegramPresentationTheme, isBubbled: Bool = false) -> ChatUnsupportedPapercutLayout {
        let language = appCurrentLanguage
        let fonts = PresentationTheme.current.fonts
        lock.lock()
        defer { lock.unlock() }

        if let cached = cached[isBubbled], cached.width == width, cached.presentation === presentation,
           cached.language === language, cached.fonts === fonts {
            return cached.layout
        }

        let layout = ChatCompactUnsupportedItem.makeLayout(presentation: presentation, isBubbled: isBubbled)
        layout.measure(width: width)
        cached[isBubbled] = Entry(width: width, presentation: presentation, language: language, fonts: fonts, layout: layout)
        return layout
    }
}

struct ChatUnsupportedWarningLoomLibrary {
    struct Artwork {
        let image: CGImage
        let frame: CGRect
        let panel: CGImage?

        init(image: CGImage, frame: CGRect, panel: CGImage? = nil) {
            self.image = image
            self.frame = frame
            self.panel = panel
        }

        private static let shape = LoomShape.of(sorted: ["h", "kind", "s", "svc", "w", "x", "y"])

        private static let panelShape = LoomShape.of(sorted: ["h", "kind", "p", "s", "svc", "w", "x", "y"])

        func admit(images: ChatLoomBubbleImages) -> ChatLoomTextBubble.Registered? {
            let sources = panel.map { [image, $0] } ?? [image]
            guard let names = images.admit(sources), let name = names.first else { return nil }
            var fields: [Value] = [
                .double(frame.height), .string("unsupported"), .string(name), .bool(true),
                .double(frame.width), .double(frame.minX), .double(frame.minY)
            ]
            let shape: LoomShape
            if let panelName = names.dropFirst().first {
                fields.insert(.string(panelName), at: 2)
                shape = Self.panelShape
            } else {
                shape = Self.shape
            }
            let value = Value.record(LoomRecord(shape: shape, values: fields))
            return ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: value, registrations: [],
                                                cost: 0, links: [:], regions: [], families: .service)
        }
    }

    private var cached: (layout: ChatUnsupportedPapercutLayout, palette: Int, scale: CGFloat, image: CGImage, panel: CGImage?)?

    mutating func artwork(_ row: ChatCompactUnsupportedItem, palette: Int, scale: CGFloat) -> Artwork? {
        let frame = row.cardFrame
        let layout = row.layout
        let region = layout.pillRect(in: frame)
        guard scale == System.backingScale,
              ChatLoomDrawnService.valid(frame), ChatLoomDrawnService.valid(region), frame.contains(region) else { return nil }
        if let cached, cached.layout === layout, cached.palette == palette, cached.scale == scale {
            return Artwork(image: cached.image, frame: frame, panel: cached.panel)
        }
        guard let image = generateImage(frame.size, scale: scale, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            layout.draw(in: context, rect: bounds)
        }) else { return nil }
        let panel: CGImage?
        if layout.style.isFlat {
            panel = nil
        } else {
            guard let background = generateImage(frame.size, scale: scale, rotatedContext: { size, context in
                let bounds = CGRect(origin: .zero, size: size)
                context.clear(bounds)
                layout.drawCompactPanel(in: context, bounds: bounds)
            }) else { return nil }
            panel = background
        }
        cached = (layout, palette, scale, image, panel)
        return Artwork(image: image, frame: frame, panel: panel)
    }
}
