import Cocoa
import ColorPalette
import ImageIO
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit
import ThemeSettings

enum NewThemeLoomLibrary {
    static func make(context: any AccountContextProtocol, palette: ColorPalette) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("newTheme.suggestedName") { _, _, update in
            let input = themeNameInputs(palette)
            update(.record([
                "adjective": .string(input.adjective),
                "accent": .record(["r": .int(Int(input.accent.r)), "g": .int(Int(input.accent.g)), "b": .int(Int(input.accent.b))]),
                "colors": .list(input.colors.map { color in
                    .record(["name": .string(color.name), "r": .int(Int(color.r)), "g": .int(Int(color.g)), "b": .int(Int(color.b))])
                }),
            ]))
            return {}
        }
        libraries.implementSource("newTheme.create") { args, _, update in
            guard let name = args.first?.asString, !name.isEmpty else {
                update(.string("idle"))
                return {}
            }
            return create(context: context, palette: palette, name: name, update: update)
        }
        libraries.implementAction("newTheme.export") { args, _ in
            guard let name = args.first?.asString else { return }
            exportPalette(palette: palette.withUpdatedName(name)) { path in
                if let path {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
        return libraries
    }

    private static func create(context: any AccountContextProtocol, palette: ColorPalette, name: String, update: @escaping (Value) -> Void) -> () -> Void {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("palette")
        let data = Data(palette.toString.utf8)
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            update(.string("failed"))
            return {}
        }
        let resource = LocalFileReferenceMediaResource(localFilePath: file.path, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true, size: Int64(data.count))
        let preview = SettingsHooks.shared.generateThemePreview(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
        let accountManager = context.sharedContext.accountManager
        var finished = false
        func finish(_ status: String) {
            guard !finished else { return }
            finished = true
            update(.string(status))
        }
        let signal = TelegramCore.createTheme(account: context.account, title: name, resource: resource, thumbnailData: png(preview), settings: nil)
            |> filter { result in
                if case .result = result { return true }
                return false
            }
            |> take(1)
            |> afterDisposed {
                DispatchQueue.main.async {
                    try? FileManager.default.removeItem(at: file)
                    finish("cancelled")
                }
            }
        let disposable = showModalProgress(signal: signal, for: context.window).start(next: { result in
            if case let .result(cloudTheme) = result {
                _ = updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedCloudTheme(cloudTheme) }).start()
                finish("created")
            }
        }, error: { _ in
            finish("failed")
        }, completed: {
            finish("failed")
        })
        return {
            finished = true
            disposable.dispose()
        }
    }

    private static func png(_ image: CGImage) -> Data? {
        guard let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
