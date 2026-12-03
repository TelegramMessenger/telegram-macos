import AppKit
import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

final class StudioFileImages: LoomImageSource {
    static let prefix = "studio-file:"
    let directory: URL

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let file = URL(fileURLWithPath: String(name.dropFirst(Self.prefix.count))).standardizedFileURL
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard file.deletingLastPathComponent().path == directory.path, file.pathExtension == "png",
              values?.isRegularFile == true, values?.isSymbolicLink != true, let size = values?.fileSize,
              (1...8 * 1024 * 1024).contains(size), let image = NSImage(contentsOf: file) else {
            update(nil, false)
            return nil
        }
        var rect = CGRect(origin: .zero, size: image.size)
        update(image.cgImage(forProposedRect: &rect, context: nil, hints: nil), false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, update: update)
    }
}

enum StudioTelegramTheme {
    static func theme(dark: Bool) -> LoomTheme {
        if dark {
            return LoomTheme(colors: [
                "text": LoomTheme.rgb(0xFFFFFF),
                "secondary": LoomTheme.rgb(0xB1C3D5),
                "muted": LoomTheme.rgb(0x7A90A6),
                "accent": LoomTheme.rgb(0x2EA6FF),
                "accentText": LoomTheme.rgb(0xFFFFFF),
                "accentSoft": LoomTheme.rgb(0x2EA6FF, 0.18),
                "background": LoomTheme.rgb(0x18222D),
                "editorBg": LoomTheme.rgb(0x18222D),
                "groupedBackground": LoomTheme.rgb(0x101820),
                "surface": LoomTheme.rgb(0x213040),
                "surfaceStrong": LoomTheme.rgb(0x2A3C50),
                "card": LoomTheme.rgb(0x1D2936),
                "separator": LoomTheme.rgb(0x213040),
                "red": LoomTheme.rgb(0xEF5B5B),
                "green": LoomTheme.rgb(0x49AD51),
                "orange": LoomTheme.rgb(0xFFB020),
                "blue": LoomTheme.rgb(0x2EA6FF),
                "white": LoomTheme.rgb(0xFFFFFF),
                "black": LoomTheme.rgb(0x000000),
                "clear": LoomTheme.rgb(0, 0),
            ], isDark: true)
        }
        return LoomTheme(colors: [
            "text": LoomTheme.rgb(0x000000),
            "secondary": LoomTheme.rgb(0x707579),
            "muted": LoomTheme.rgb(0x999999),
            "accent": LoomTheme.rgb(0x2481CC),
            "accentText": LoomTheme.rgb(0xFFFFFF),
            "accentSoft": LoomTheme.rgb(0x2481CC, 0.12),
            "background": LoomTheme.rgb(0xFFFFFF),
            "editorBg": LoomTheme.rgb(0xFFFFFF),
            "groupedBackground": LoomTheme.rgb(0xF4F4F4),
            "surface": LoomTheme.rgb(0xEFEFF1),
            "surfaceStrong": LoomTheme.rgb(0xE5E5EA),
            "card": LoomTheme.rgb(0xFFFFFF),
            "separator": LoomTheme.rgb(0xEAEAEA),
            "red": LoomTheme.rgb(0xFF3B30),
            "green": LoomTheme.rgb(0x239B56),
            "orange": LoomTheme.rgb(0xD97706),
            "blue": LoomTheme.rgb(0x2481CC),
            "white": LoomTheme.rgb(0xFFFFFF),
            "black": LoomTheme.rgb(0x000000),
            "clear": LoomTheme.rgb(0, 0),
        ], isDark: false)
    }

    static var systemAppearance: NSAppearance {
        if #available(macOS 10.14, *) { return NSApplication.shared.effectiveAppearance }
        return NSAppearance.current ?? NSAppearance(named: .aqua) ?? NSAppearance()
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.loomIsDark
    }
}

final class StudioLoomScreen {
    let view: LoomView
    var onRefresh: (() -> Void)?
    private let localize: (String) -> String
    private var appearanceObservation: NSKeyValueObservation?
    private var refreshScheduled = false

    init(document id: String, localize: @escaping (String) -> String, images: LoomImageSource? = nil, frame: NSRect) {
        self.localize = localize
        let document = try! StudioPanelDocuments.document(id)
        view = LoomView(document: document, context: LoomUIContext(theme: StudioTelegramTheme.theme(dark: StudioTelegramTheme.isDark(StudioTelegramTheme.systemAppearance)), localize: localize),
                        initialState: [:], frame: frame, trust: .app)
        if let images { view.images = images }
        appearanceObservation = view.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            self?.applyAppearance()
        }
    }

    func setTheme(dark: Bool) {
        view.update(context: LoomUIContext(theme: StudioTelegramTheme.theme(dark: dark), localize: localize))
    }

    func follow(_ session: StudioDeveloperSession) {
        let previous = session.onChange
        session.onChange = { [weak self] in
            previous?()
            self?.scheduleRefresh()
        }
    }

    private func applyAppearance() {
        setTheme(dark: StudioTelegramTheme.isDark(view.effectiveAppearance))
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.onRefresh?()
        }
    }
}
