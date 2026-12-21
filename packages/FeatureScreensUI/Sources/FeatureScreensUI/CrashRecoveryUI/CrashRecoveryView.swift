import Cocoa
import LoomCore
import LoomAppKit; import PlatformLoom; import Colors; import TelegramTheme
import LoomUI
import ColorPalette
import Localization

private func recoveryImages(_ palette: ColorPalette) -> [String: CGImage] {
    let side = CrashRecoveryView.iconSize * System.backingScale
    var images: [String: CGImage] = [:]
    images["recovery.icon"] = Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: side, height: side))
    guard #available(macOS 11.0, *) else { return images }
    let configuration = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
    func symbol(_ name: String, _ tint: NSColor) -> CGImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)?.precomposed(tint)
    }
    images["download"] = symbol("arrow.down.circle.fill", palette.accent)
    images["ready"] = symbol("checkmark.seal.fill", palette.accent)
    images["upToDate"] = symbol("checkmark.circle.fill", palette.greenUI)
    images["warning"] = symbol("exclamationmark.triangle.fill", .systemOrange)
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
    switch update {
    case .appStore: return .string("appStore")
    case .website: return .string("website")
    case .updater: return .string("updater")
    }
}

private func statusValue(_ state: CrashRecoveryUpdateState) -> Value {
    switch state {
    case .checking: return .record(["kind": .string("checking")])
    case let .downloading(version, current, total):
        let currentSize = total > 0 ? ByteCountFormatter.string(fromByteCount: Int64(current), countStyle: .file) : ""
        let totalSize = total > 0 ? ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file) : ""
        return .record([
            "kind": .string("downloading"), "version": .string(version), "current": .int(current), "total": .int(total),
            "currentSize": .string(currentSize), "totalSize": .string(totalSize)
        ])
    case let .preparing(version): return .record(["kind": .string("preparing"), "version": .string(version)])
    case let .readyToInstall(version): return .record(["kind": .string("readyToInstall"), "version": .string(version)])
    case .installing: return .record(["kind": .string("installing")])
    case .upToDate: return .record(["kind": .string("upToDate")])
    case .failed: return .record(["kind": .string("failed")])
    }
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
        colors["accentText"] = ((palette.accent.usingColorSpace(.sRGB) ?? palette.accent).lightness > 0.8 ? NSColor.black : NSColor.white).cgColor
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
        ], frame: NSMakeRect(0, 0, CrashRecoveryView.width, 400), trust: .app, startsSources: false, rendersInitially: false)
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
