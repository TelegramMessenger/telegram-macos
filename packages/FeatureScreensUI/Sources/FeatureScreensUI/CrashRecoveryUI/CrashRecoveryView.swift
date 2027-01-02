import Foundation
import LoomApp
import PlatformServices; import LoomSignalBridge; import Colors; import TelegramTheme
import LoomUI
import ColorPalette
import Localization

private func loadRecoveryDocument() -> Document? {
    let packageName = "FeatureScreensUI_FeatureScreensUI"
    for bundle in [Bundle.main, Bundle(for: CrashRecoveryView.self)] {
        if let packageURL = ["bundle", "resources"].lazy.compactMap({ bundle.url(forResource: packageName, withExtension: $0) }).first, let package = Bundle(url: packageURL),
           let resource = package.url(forResource: "recovery.window", withExtension: "loomb", subdirectory: "Loom"),
           let data = try? Data(contentsOf: resource),
           let document = try? Document(data: data) { return document }
    }
    return nil
}

private func updateKindValue(_ update: CrashRecoveryUpdate) -> Value {
    switch update {
    case .appStore: "appStore"
    case .website: "website"
    case .updater: "updater"
    }
}

private func statusValue(_ state: CrashRecoveryUpdateState) -> Value {
    switch state {
    case .checking: return ["kind": "checking"]
    case .installing: return ["kind": "installing"]
    case .upToDate: return ["kind": "upToDate"]
    case .failed: return ["kind": "failed"]
    case let .preparing(version): return ["kind": "preparing", "version": .string(version)]
    case let .readyToInstall(version): return ["kind": "readyToInstall", "version": .string(version)]
    case let .downloading(version, current, total):
        func size(_ bytes: Int) -> Value {
            total > 0 ? .string(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) : ""
        }
        return [
            "kind": "downloading", "version": .string(version),
            "current": .int(current), "total": .int(total),
            "currentSize": size(current), "totalSize": size(total)
        ]
    }
}

final class CrashRecoveryView {
    static let width: CGFloat = 420, iconSize: CGFloat = 84
    let page: LoomApplicationPage
    init?(palette: ColorPalette) {
        guard let document = loadRecoveryDocument() else { return nil }
        let side = CrashRecoveryView.iconSize * System.backingScale
        let icon = Platform.current.application.icon?.bitmap(pixelSize: CGSize(width: side, height: side))?.cgImage
        var theme = palette.isDark ? LoomTheme.dark : LoomTheme.light
        var colors = theme.colors
        colors["text"] = palette.text.cgColor
        colors["secondary"] = palette.grayText.cgColor
        colors["accent"] = palette.accent.cgColor
        colors["accentText"] = palette.underSelectedColor.cgColor
        colors["red"] = palette.redUI.cgColor
        colors["green"] = palette.greenUI.cgColor
        theme.colors = colors
        theme.imageScale = System.backingScale
        theme.images = { $0 == "recovery.icon" ? icon : nil }
        var context = LoomUIContext(theme: theme, localize: _NSLocalizedString)
        context.format = { key, args in
            let text = translate(key: key, args.map { $0.text })
            return text == "UndefinedKey" ? nil : text
        }
        let installedTheme = presentation
        Hosts.current.useSystemGlass(in: &context) { installedTheme.colors }

        let hasGlow: Bool
        if #available(macOS 10.14, *) { hasGlow = true } else { hasGlow = false }
        page = LoomApplicationPage(id: "recovery.window", document: document, context: context, initialState: [
            "hasGlow": .bool(hasGlow), "appearance": .string(palette.isDark ? "dark" : "light")
        ], frame: CGRect(x: 0, y: 0, width: CrashRecoveryView.width, height: 400), trust: .app)
        guard let view = page.platformView else { return nil }
        page.startSources()
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.autoresizingMask = [.width, .height]
    }
    var requiredHeight: CGFloat {
        page.platformView.updateNow()
        return page.platformView.pageRect(id: "content").map { ceil($0.height) } ?? 400
    }
    func update(update: CrashRecoveryUpdate, state: CrashRecoveryUpdateState, openedExternal: Bool, animated: Bool) {
        page.handle("setStatus", [
            updateKindValue(update),
            statusValue(state), .bool(openedExternal), .bool(animated)
        ])
        page.platformView.updateNow()
    }
    func setConfirming(_ confirming: Bool, animated: Bool) {
        page.handle("setConfirming", [.bool(confirming), .bool(animated)])
        page.platformView.updateNow()
    }
}
