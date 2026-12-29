import PlatformServices
import FeatureNavigation
import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import ThemeSettings

public func presentAvatarConstructor(context: any AccountContextProtocol, for window: PlatformWindow? = nil, photo: @escaping (Signal<LoomPixelImage, NoError>) -> Void, video: @escaping (Signal<VideoAvatarState, NoError>) -> Void) {
    LoomScreens.present("avatar.constructor", context: context, native: ["peerId": context.peerId, "avatar": AvatarConstructorSession(context: context, photo: photo, video: video)], window: window)
}

private final class AvatarConstructorSession: LoomScreenLibrary {
    private static let premiumPreviewWidth: CGFloat = 540
    private static let stickerPrefix = "avatarConstructor:sticker:"
    private let context: any AccountContextProtocol
    private let photo: (Signal<LoomPixelImage, NoError>) -> Void
    private let video: (Signal<VideoAvatarState, NoError>) -> Void
    private var files: [String: TelegramMediaFile] = [:]
    private var pickers: [String: LoomScreenHost] = [:]
    private var pickerChanged: [String: (Value) -> Void] = [:]
    let images: AvatarPatternLoomImages
    private let premiumPreview: StickerPremiumPreview
    private let wallpapersDisposable = MetaDisposable()
    private weak var screen: LoomScreenController?

    init(context: any AccountContextProtocol, photo: @escaping (Signal<LoomPixelImage, NoError>) -> Void, video: @escaping (Signal<VideoAvatarState, NoError>) -> Void) {
        (self.context, self.photo, self.video) = (context, photo, video)
        self.premiumPreview = StickerPremiumPreview(account: context.account)
        self.images = AvatarPatternLoomImages(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
    }

    deinit {
        wallpapersDisposable.dispose()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { command, args, call in
            if command == "set", case let .record(still)? = args.first { self.set(still) }
            call.reply(.null)
        }
        (screen.media, screen.layers, screen.images) = (media, layers, images)
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        let wallpapers = screen.hostObject("avatar.wallpapers") { ValuePromise<[TelegramWallpaper]>(ignoreRepeated: true) }
        wallpapersDisposable.set((wallpapers.get() |> deliverOnMainQueue).start(next: { [images] wallpapers in
            for raw in wallpapers {
                guard case let .file(file) = raw, file.isPattern, !file.settings.colors.isEmpty else { continue }
                images.patterns["p\(file.file.fileId.id)-\(file.slug)"] = Wallpaper(raw)
            }
        }))
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, changed in
            guard let self else { return nil }
            let name = element.style.image
            guard name.hasPrefix("avatarConstructor:") else { return nil }
            let kind = String(name.dropFirst("avatarConstructor:".count))
            guard kind == "emojis" || kind == "stickers" else { return nil }
            if self.pickers[kind] == nil {
                let id = kind == "emojis" ? "entertainment.emojies" : "entertainment.stickers"
                guard let page = LoomScreens.controller(id, context: self.context, state: ["mode": "selectAvatar"]) as? LoomScreenController else { return nil }
                page.onResult = { [weak self, weak page] result in
                    guard case let .record(record) = result, let file = page?.stickerFiles.file(record["file"]?.text ?? "") else { return }
                    self?.send(kind, event: record["premium"] == true ? "premium" : "pick", file: file)
                }
                page.loadViewIfNeeded()
                self.pickers[kind] = page
            }
            guard let picker = self.pickers[kind] else { return nil }
            self.pickerChanged[kind] = changed
            return LoomViewSlot(picker.view, owner: picker)
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self else { return nil }
            let name = element.style.image
            if name.hasPrefix(Self.stickerPrefix) {
                return self.resolveFile(String(name.dropFirst(Self.stickerPrefix.count))).map { self.premiumPreview.stickerLayer(file: $0) }
            }
            return self.premiumPreview.hostedLayer(for: element)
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

    private func send(_ kind: String, event: String, file: TelegramMediaFile) {
        files["\(file.fileId.namespace):\(file.fileId.id)"] = file
        var fields: [String: Value] = [
            "event": .string(event),
            "file": fileRecord(file),
        ]
        if event == "premium" {
            fields["preview"] = premiumPreview.rawRecord(file: file, width: Self.premiumPreviewWidth, dark: theme.colors.isDark)
        }
        pickerChanged[kind]?(.record(fields))
    }

    func set(_ still: LoomRecord) {
        let number = { (key: String) in CGFloat(still[key]?.asDouble ?? 0) }
        let background: MediaObjectToAvatar.Background
        if let wallpaper = images.patterns[still["pattern"]?.text ?? ""] {
            background = .pattern(wallpaper, avatarPatternPalette(dark: still["dark"]?.isTruthy == true))
        } else {
            background = .colors(still["colors"]?.asList?.compactMap(\.asInt) ?? [])
        }
        let object = MediaObjectToAvatar(context: context, background: background, zoom: number("scale"), offset: CGPoint(x: number("x"), y: number("y")))
        guard let file = resolveFile(still["file"]?.text ?? "") else {
            photo(object.picture(text: still["text"]?.text ?? "", size: number("textSize")))
            return
        }
        if file.isAnimated && file.isVideo || file.isVideoSticker || file.isAnimatedSticker || file.isVideoEmoji {
            video(object.video(file))
        } else {
            photo(object.picture(sticker: file))
        }
    }
}
