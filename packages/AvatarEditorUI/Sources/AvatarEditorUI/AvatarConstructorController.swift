import ColorPalette
import CoreGraphics
import Foundation
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import ThemeSettings

public enum AvatarConstructor {
    public static func register(deliver: @escaping (LoomScreenArguments, MediaObjectToAvatar) -> Void) {
        LoomScreenRegistry.registerScreen("avatar.constructor", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            let session = AvatarConstructorSession(context: context, videoSignal: args.native("deliver") ?? { deliver(args, $0) })
            let libraries = LoomTelegramLibraries.requests { command, args, call in
                if command == "set", args.count >= 6 {
                    session.set(file: args[0].text, color: args[1].text, text: args[2].text, scale: CGFloat(args[3].asDouble ?? 0.8), offset: NSMakePoint(CGFloat(args[4].asDouble ?? 0), CGFloat(args[5].asDouble ?? 0)))
                }
                call.reply(.null)
            }
            return LoomScreenConfiguration(state: ["peerId": .string(String(context.peerId.toInt64())), "gradients": session.gradientSwatches],
                libraries: libraries, media: session.media, layers: session.layers, images: session.images, configure: { content in
                    if let modal = content as? LoomScreenModal { session.attach(to: modal.screen) }
                })
        }
    }
}

private final class AvatarConstructorSession {
    private static let premiumPreviewWidth: CGFloat = 540
    private static let stickerPrefix = "avatarConstructor:sticker:"
    private let context: any AccountContextProtocol
    private let videoSignal: (MediaObjectToAvatar) -> Void
    private var backgrounds: [String: MediaObjectToAvatar.Object.Background] = [:]
    let gradientSwatches: Value
    private var files: [String: TelegramMediaFile] = [:]
    private var pickers: [String: LoomScreenHost] = [:]
    private var pickerChanged: [String: (Value) -> Void] = [:]
    let images: AvatarPatternLoomImages
    private let premiumPreview: (any AvatarEditorStickerPremiumPreview)?
    private let wallpapersDisposable = MetaDisposable()
    private weak var screen: LoomScreenController?

    init(context: any AccountContextProtocol, videoSignal: @escaping (MediaObjectToAvatar) -> Void) {
        self.context = context
        self.videoSignal = videoSignal
        self.premiumPreview = AppActions.perform(.avatarEditorMakeStickerPremiumPreview, context) ?? nil
        self.images = AvatarPatternLoomImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        var swatches: [Value] = []
        for index in 0 ..< 7 {
            let pair = dayClassicPalette.peerColors(index)
            let colors = [pair.top, pair.bottom].map { Self.deviceRGB($0.cgColor) }
            let id = "g\(index)"
            backgrounds[id] = .colors(colors)
            swatches.append(.record(["id": .string(id), "colors": .list(colors.map { .int($0) })]))
        }
        self.gradientSwatches = .list(swatches)
    }

    deinit {
        wallpapersDisposable.dispose()
    }

    func attach(to screen: LoomScreenController) {
        self.screen = screen
        let wallpapers = screen.hostObject("avatar.wallpapers") { ValuePromise<[TelegramWallpaper]>(ignoreRepeated: true) }
        wallpapersDisposable.set((wallpapers.get() |> deliverOnMainQueue).start(next: { [weak self] wallpapers in
            guard let self else { return }
            for raw in wallpapers {
                guard case let .file(file) = raw, file.isPattern else { continue }
                let wallpaper = Wallpaper(raw)
                guard case let .file(slug, mediaFile, settings, _, _) = wallpaper, !settings.colors.isEmpty else { continue }
                let key = "p\(mediaFile.fileId.id)-\(slug)"
                for palette in [dayClassicPalette, nightAccentPalette] {
                    let id = key + (palette.isDark ? "-n" : "-d")
                    self.backgrounds[id] = .pattern(wallpaper, palette)
                    _ = self.images.register(id, wallpaper: wallpaper, palette: palette)
                }
            }
        }))
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self else { return nil }
            let name = element.style.image
            guard name.hasPrefix("avatarConstructor:") else { return nil }
            let kind = String(name.dropFirst("avatarConstructor:".count))
            guard kind == "emojis" || kind == "stickers", let picker = self.picker(kind) else { return nil }
            self.pickerChanged[kind] = changed
            return LoomViewSlot(picker.view, owner: picker)
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self, let preview = self.premiumPreview else { return nil }
            let name = element.style.image
            if name.hasPrefix(Self.stickerPrefix) {
                return self.resolveFile(String(name.dropFirst(Self.stickerPrefix.count))).map { preview.stickerLayer(file: $0) }
            }
            return preview.hostedLayer(for: element)
        }
    }

    private func resolveFile(_ key: String) -> TelegramMediaFile? {
        if let file = files[key] { return file }
        let parts = key.split(separator: ":", maxSplits: 1)
        if parts.count == 2, let id = Int64(parts[1]) {
            return screen?.stickerFiles.file(id: id)
        }
        return nil
    }

    private func fileRecord(_ file: TelegramMediaFile) -> Value {
        let size = file.dimensions?.size
        return .record([
            "key": .string("\(file.fileId.namespace):\(file.fileId.id)"),
            "width": size.map { .double(Double($0.width)) } ?? .null,
            "height": size.map { .double(Double($0.height)) } ?? .null,
        ])
    }

    private func picker(_ kind: String) -> LoomScreenHost? {
        if let picker = pickers[kind] { return picker }
        let picker: LoomScreenHost?
        if kind == "emojis" {
            picker = AppActions.perform(.avatarEditorMakeEmojiPicker, context, ({ [weak self] file in
                self?.send(kind, event: "pick", file: file)
            }, { [weak self] file, _ in
                self?.send(kind, event: "premium", file: file)
            })) ?? nil
        } else {
            picker = AppActions.perform(.avatarEditorMakeStickerPicker, context, ({ [weak self] file in
                self?.send(kind, event: "pick", file: file)
            }, { [weak self] file, _ in
                self?.send(kind, event: "premium", file: file)
            })) ?? nil
        }
        guard let picker else { return nil }
        picker.loadViewIfNeeded()
        pickers[kind] = picker
        return picker
    }

    private func send(_ kind: String, event: String, file: TelegramMediaFile) {
        files["\(file.fileId.namespace):\(file.fileId.id)"] = file
        var fields: [String: Value] = [
            "event": .string(event),
            "file": fileRecord(file),
        ]
        if event == "premium", let preview = premiumPreview?.rawRecord(file: file, width: Self.premiumPreviewWidth, dark: theme.colors.isDark) {
            fields["preview"] = preview
        }
        pickerChanged[kind]?(.record(fields))
    }

    private static func deviceRGB(_ color: CGColor) -> Int {
        let rgb = color.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? color
        guard let components = rgb.components, components.count >= 3 else { return 0 }
        let component: (CGFloat) -> Int = { Int(max(0, min(255, ($0 * 255).rounded()))) }
        return (component(components[0]) << 16) | (component(components[1]) << 8) | component(components[2])
    }

    func set(file key: String, color: String, text: String, scale: CGFloat, offset: NSPoint) {
        guard let background = backgrounds[color] ?? backgrounds["g1"] else { return }
        let source: MediaObjectToAvatar.Object.Foreground.Source
        if let file = resolveFile(key) {
            if file.isAnimated && file.isVideo {
                source = .gif(file)
            } else if file.isVideoSticker || file.isAnimatedSticker || file.isVideoEmoji {
                source = .animated(file)
            } else {
                source = .sticker(file)
            }
        } else {
            source = .emoji(text, .white)
        }
        let object = MediaObjectToAvatar(context: context, object: .init(foreground: .init(type: source, zoom: scale, offset: offset), background: background))
        videoSignal(object)
    }
}
