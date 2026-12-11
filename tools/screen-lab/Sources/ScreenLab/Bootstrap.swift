import AppKit
import TGUIKit
import ColorPalette
import ThemeSettings
import InAppSettings
import TelegramTheme
import Localization
import InstantPageRendering
import InputView
import LoomUI
import SwiftMath
import ImageDecodeXPC
import ImageDecodeServer

enum Repo {
    static let root = ProcessInfo.processInfo.environment["SCREENLAB_REPO"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static func url(_ path: String) -> URL {
        root.appendingPathComponent(path)
    }
}

enum Bootstrap {
    private static var retained: [NSImage] = []

    private static let installed: Void = {
        installEnglishCatalog()
        _ = _NSLocalizedString("Modal.Send")
        _ = NSApplication.shared
        installLegacyPresentationAdapters()
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        _ = NSSpellChecker.shared
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode", "Icon_NavigationBack", "Icon_EmojiLock", "Icon_GroupInfo_Welcome", "Icon_Menu_More", "Icon_Menu_Selected", "Icon_Pip_Close", "Icon_ChatIV", "Icon_InlineBotWeb", "textSpeckle_Normal"] {
            let image = Assets.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
        ChatInputTextLabels.make = { LoomAttributedText(frame: .zero) }
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { latex, fontSize, textColor, mode, authoring in
            let mode: MTMathUILabelMode = mode == .inline ? .text : .display
            let rendered = authoring
                ? MTMathRenderer.renderForAuthoring(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode)
                : MTMathRenderer.render(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode)
            return rendered.map {
                InstantPageMathRenderResult(image: $0.image, size: $0.size, width: $0.width, ascent: $0.ascent, descent: $0.descent)
            }
        }, detectLinks: { attributedString in
            let text = attributedString.string
            let source = text as NSString
            for link in detectedTextLinks(in: text, type: [.Links]) {
                attributedString.addAttribute(.link, value: source.substring(with: link.range), range: link.range)
            }
        }))
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { Assets.theme($0) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) },
            chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }))
        let telegramTheme = generateTheme(palette: ProcessInfo.processInfo.environment["SCREENLAB_DARK"] != nil ? nightAccentPalette : dayClassicPalette, cloudTheme: nil, bubbled: ProcessInfo.processInfo.environment["SCREENLAB_BUBBLED"] != nil, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: System.liquidGlass)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }

    private static func installEnglishCatalog() {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("screen-lab-l10n-\(getpid())")
        let folder = directory.appendingPathComponent("en-catalog.lproj")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("Localizable.strings")
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.createSymbolicLink(at: target, withDestinationURL: Repo.url("Telegram-Mac/en.lproj/Localizable.strings"))
        setEnglishCatalogCopyDirectory(directory)
        atexit_b { try? FileManager.default.removeItem(at: directory) }
    }
}

enum LabImageDecoder {
    private static let installation: (ImageDecodeService, NSXPCListener) = {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        ImageDecodeClient.install(ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) })
        return (service, listener)
    }()

    static func install() {
        _ = installation
    }
}

enum Assets {
    static let catalog = Repo.url("Telegram-Mac/Assets.xcassets")

    static func key(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static let index: [String: URL] = {
        var map: [String: URL] = [:]
        let enumerator = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "imageset" {
                map[key(url.deletingPathExtension().lastPathComponent)] = url
            }
        }
        return map
    }()

    static func load(_ directory: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else {
            return nil
        }
        if let svg = entries.compactMap({ $0["filename"] as? String }).first(where: { $0.hasSuffix(".svg") }) {
            return NSImage(contentsOf: directory.appendingPathComponent(svg))
        }
        let image = NSImage()
        for entry in entries {
            guard let file = entry["filename"] as? String, let rep = NSImageRep(contentsOf: directory.appendingPathComponent(file)) else {
                continue
            }
            let scale = CGFloat(Double((entry["scale"] as? String ?? "1x").dropLast()) ?? 1)
            if !(rep is NSPDFImageRep) {
                rep.size = NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
            }
            image.addRepresentation(rep)
            image.size = rep.size
        }
        return image.representations.isEmpty ? nil : image
    }

    static func named(_ name: String) -> NSImage {
        index[key(name)].flatMap(load) ?? stub(name)
    }

    static func theme(_ value: TelegramThemeImage) -> NSImage {
        let name = key(String(describing: value))
        return (index[name] ?? index[name + "color"]).flatMap(load) ?? stub(name)
    }

    static func stub(_ name: String) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            NSRect(x: 6, y: 0, width: 4, height: rect.height).fill()
            return true
        }
    }
}

extension LoomAttributedText: @retroactive ChatInputTextLabel {
}
