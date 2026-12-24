import Foundation
import LoomCore
import PlatformServices; import PlatformLoom; import Colors; import TelegramTheme
import LoomUI
import ColorPalette
import Localization

private func recoveryImages(_ palette: ColorPalette) -> [String: LoomPixelImage] {
    let side = CrashRecoveryView.iconSize * System.backingScale
    var images: [String: LoomPixelImage] = [:]
    images["recovery.icon"] = Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: side, height: side))?.cgImage
    guard #available(macOS 11.0, *) else { return images }
    func symbol(_ name: String, _ tint: PlatformColor) -> LoomPixelImage? {
        LoomImage(symbol: name, size: 22, weight: .semibold)?.precomposed(tint.cgColor)
    }
    images["download"] = symbol("arrow.down.circle.fill", palette.accent)
    images["ready"] = symbol("checkmark.seal.fill", palette.accent)
    images["upToDate"] = symbol("checkmark.circle.fill", palette.greenUI)
    images["warning"] = symbol("exclamationmark.triangle.fill", PlatformColor(.systemOrange))
    images["appStore"] = symbol("arrow.down.app.fill", palette.accent) ?? images["download"]
    images["website"] = symbol("safari.fill", palette.accent)
    return images
}

private func loadRecoveryDocument() -> Document? {
    let packageName = "FeatureScreensUI_FeatureScreensUI"
    for bundle in [Bundle.main, Bundle(for: CrashRecoveryView.self)] {
        if let packageURL = bundle.url(forResource: packageName, withExtension: "bundle"), let package = Bundle(url: packageURL),
           let resource = package.url(forResource: "recovery.window", withExtension: "loomb", subdirectory: "Loom"),
           let data = try? Data(contentsOf: resource),
           let document = try? Document(data: data) { return document }
    }
    return nil
}

private func updateKindValue(_ update: CrashRecoveryUpdate) -> Value {
    let kind: CrashRecoveryUpdateKind
    switch update {
    case .appStore: kind = .appStore
    case .website: kind = .website
    case .updater: kind = .updater
    }
    return .string(CrashRecoveryStateFormatting.kindKey(kind))
}

private func statusValue(_ state: CrashRecoveryUpdateState) -> Value {
    let snapshot: CrashRecoveryStatusSnapshot
    switch state {
    case .checking: snapshot = .checking
    case let .downloading(version, current, total): snapshot = .downloading(version: version, current: current, total: total)
    case let .preparing(version): snapshot = .preparing(version: version)
    case let .readyToInstall(version): snapshot = .readyToInstall(version: version)
    case .installing: snapshot = .installing
    case .upToDate: snapshot = .upToDate
    case .failed: snapshot = .failed
    }
    let fields = CrashRecoveryStateFormatting.statusFields(snapshot) {
        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
    }
    var record: [String: Value] = ["kind": .string(fields.kind)]
    if let version = fields.version { record["version"] = .string(version) }
    if let current = fields.current { record["current"] = .int(current) }
    if let total = fields.total { record["total"] = .int(total) }
    if let currentSize = fields.currentSize { record["currentSize"] = .string(currentSize) }
    if let totalSize = fields.totalSize { record["totalSize"] = .string(totalSize) }
    return .record(record)
}

final class CrashRecoveryView {
    static let width: CGFloat = 420, iconSize: CGFloat = 84
    let loomView: LoomView
    init?(palette: ColorPalette) {
        guard let document = loadRecoveryDocument() else { return nil }
        let images = recoveryImages(palette)
        var theme = palette.isDark ? LoomTheme.dark : LoomTheme.light
        var colors = theme.colors
        colors["text"] = palette.text.cgColor
        colors["secondary"] = palette.grayText.cgColor
        colors["accent"] = palette.accent.cgColor
        colors["accentText"] = (palette.accent.sRGB.lightness > 0.8 ? PlatformColor.black : PlatformColor.white).cgColor
        colors["red"] = palette.redUI.cgColor
        theme.colors = colors
        theme.imageScale = System.backingScale
        theme.images = { images[$0] }
        var context = LoomUIContext(theme: theme, localize: _NSLocalizedString)
        context.format = { key, args in
            let text = translate(key: key, args.map { $0.text })
            return text == "UndefinedKey" ? nil : text
        }
        let installedTheme = presentation
        context.makeGlass = { Platform.current.glass.loomSurface($0, palette: { installedTheme.colors }) }

        let hasGlow: Bool
        if #available(macOS 10.14, *) { hasGlow = true } else { hasGlow = false }
        let availableSymbols = images.keys.filter { $0 != "recovery.icon" }.map { ($0, Value.string($0)) }
        let loom = LoomView(document: document, context: context, initialState: [
            "hasGlow": .bool(hasGlow), "appearance": .string(palette.isDark ? "dark" : "light"),
            "symbols": .record(Dictionary(uniqueKeysWithValues: availableSymbols))
        ], frame: CGRect(x: 0, y: 0, width: CrashRecoveryView.width, height: 400), trust: .app, startsSources: false, rendersInitially: false)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.autoresizingMask = [.width, .height]
        self.loomView = loom
    }
    var requiredHeight: CGFloat {
        loomView.updateNow()
        guard let stack = loomView.element(id: "content") else { return 400 }
        return ceil(stack.frame.height)
    }
    func update(update: CrashRecoveryUpdate, state: CrashRecoveryUpdateState, openedExternal: Bool, animated: Bool) {
        loomView.runtime.handle("setStatus", [
            updateKindValue(update),
            statusValue(state), .bool(openedExternal), .bool(animated)
        ])
        loomView.updateNow()
    }
    func setConfirming(_ confirming: Bool, animated: Bool) {
        loomView.runtime.handle("setConfirming", [.bool(confirming), .bool(animated)])
        loomView.updateNow()
    }
}
