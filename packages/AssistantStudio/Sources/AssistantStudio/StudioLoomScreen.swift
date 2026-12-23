import PlatformServices
import Foundation
import ImageIO
@_spi(LoomTools) import LoomUI

final class StudioFileImages: LoomImageSource {
    static let prefix = StudioFileImagesPolicy.prefix
    let directory: URL

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    func handles(_ name: String) -> Bool { StudioFileImagesPolicy.handles(name) }

    func loadImage(_ name: String, size: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let file = StudioFileImagesPolicy.resolvedPNGURL(for: name, in: directory) else {
            update(nil, false)
            return nil
        }
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true, let size = values?.fileSize,
              StudioFileImagesPolicy.isAllowedFileSize(size),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            update(nil, false)
            return nil
        }
        update(image, false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, update: update)
    }
}

enum StudioTelegramTheme {
    private static let palette: [(String, UInt32, UInt32)] = [
        ("text", 0x000000, 0xFFFFFF),
        ("secondary", 0x707579, 0xB1C3D5),
        ("muted", 0x999999, 0x7A90A6),
        ("accent", 0x2481CC, 0x2EA6FF),
        ("accentText", 0xFFFFFF, 0xFFFFFF),
        ("background", 0xFFFFFF, 0x18222D),
        ("editorBg", 0xFFFFFF, 0x18222D),
        ("groupedBackground", 0xF4F4F4, 0x101820),
        ("surface", 0xEFEFF1, 0x213040),
        ("surfaceStrong", 0xE5E5EA, 0x2A3C50),
        ("card", 0xFFFFFF, 0x1D2936),
        ("separator", 0xEAEAEA, 0x213040),
        ("red", 0xFF3B30, 0xEF5B5B),
        ("green", 0x239B56, 0x49AD51),
        ("orange", 0xD97706, 0xFFB020),
        ("blue", 0x2481CC, 0x2EA6FF),
        ("white", 0xFFFFFF, 0xFFFFFF),
        ("black", 0x000000, 0x000000),
    ]

    static func theme(dark: Bool) -> LoomTheme {
        var colors = Dictionary(uniqueKeysWithValues: palette.map { ($0.0, LoomTheme.rgb(dark ? $0.2 : $0.1)) })
        colors["accentSoft"] = LoomTheme.rgb(dark ? 0x2EA6FF : 0x2481CC, dark ? 0.18 : 0.12)
        colors["clear"] = LoomTheme.rgb(0, 0)
        return LoomTheme(colors: colors, isDark: dark)
    }

}

final class StudioLoomScreen {
    let view: LoomView
    var onRefresh: (() -> Void)?
    private let localize: (String) -> String
    private var appearanceObservation: NSKeyValueObservation?
    private var refreshScheduled = false

    init(document id: String, localize: @escaping (String) -> String, images: LoomImageSource? = nil, frame: CGRect) {
        self.localize = localize
        let document = try! StudioPanelDocuments.document(id)
        let theme = StudioTelegramTheme.theme(dark: Platform.current.application.effectiveAppearance == .dark)
        view = LoomView(document: document, context: LoomUIContext(theme: theme, localize: localize), initialState: [:], frame: frame, images: images, trust: .app)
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
        setTheme(dark: view.effectiveAppearance.loomIsDark)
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
