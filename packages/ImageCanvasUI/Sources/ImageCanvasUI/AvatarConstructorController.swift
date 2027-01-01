import PlatformServices
import FeatureNavigation
import Foundation
import InputDataUI
import LoomApp
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import ThemeSettings

public func presentAvatarConstructor(context: any AccountContextProtocol, for window: PlatformWindow? = nil, photo: @escaping (Signal<LoomPixelImage, NoError>) -> Void, video: @escaping (Signal<VideoAvatarState, NoError>) -> Void) {
    LoomScreens.present("avatar.constructor", context: context, state: ["menuIcons": LoomMenuDocument.iconSettings], native: ["peerId": context.peerId, "avatar": AvatarConstructorSession(context: context, photo: photo, video: video)], window: window)
}

private final class AvatarConstructorSession: LoomScreenLibrary {
    private let context: any AccountContextProtocol
    private let photo: (Signal<LoomPixelImage, NoError>) -> Void
    private let video: (Signal<VideoAvatarState, NoError>) -> Void
    private var pickers: [String: LoomScreenHost] = [:]
    private var pickerChanged: [String: (Value) -> Void] = [:]
    private var patterns: [String: Wallpaper] = [:]
    private var previewFrames: [String: EmojiFrameRegistration] = [:]
    private var premiumSticker: EmojiFrameRegistration?
    private var premiumEffect: FrameSourceRegistration?
    private let wallpapersDisposable = MetaDisposable()
    private weak var screen: LoomScreenController?

    init(context: any AccountContextProtocol, photo: @escaping (Signal<LoomPixelImage, NoError>) -> Void, video: @escaping (Signal<VideoAvatarState, NoError>) -> Void) {
        (self.context, self.photo, self.video) = (context, photo, video)
    }

    deinit {
        wallpapersDisposable.dispose()
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { command, args, call in
            switch command {
            case "set":
                if case let .record(still)? = args.first { self.set(still) }
            case "previewSticker":
                call.reply(self.previewSticker(args.first?.text ?? "", retaining: args.dropFirst().first?.text ?? ""))
                return
            case "releaseSticker":
                self.previewFrames[args.first?.text ?? ""] = nil
            case "releasePremium":
                self.premiumSticker = nil
                self.premiumEffect = nil
            default: break
            }
            call.reply(.null)
        }
        screen.media = media
        screen.images = LoomChainedImageSource(.prefix(avatarPatternPrefix), fallback: (context as? LoomUIContextProviding)?.loomImages) { [weak self] name, size, scale, _, update in
            guard let self else { return nil }
            return loadAvatarPattern(name, patterns: self.patterns, account: self.context.account, size: size, scale: scale, update: update)
        }
        screen.state["stillEmoji"] = .bool(context.isLite(.emoji))
        screen.state["stillStickers"] = .bool(context.isLite(.stickers))
        screen.state["stillInterface"] = .bool(context.isLite(.animations))
    }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        let wallpapers = screen.hostObject("avatar.wallpapers") { ValuePromise<[TelegramWallpaper]>(ignoreRepeated: true) }
        wallpapersDisposable.set((wallpapers.get() |> deliverOnMainQueue).start(next: { [weak self] wallpapers in
            for raw in wallpapers {
                guard case let .file(file) = raw, file.isPattern, !file.settings.colors.isEmpty else { continue }
                self?.patterns["p\(file.file.fileId.id)-\(file.slug)"] = Wallpaper(raw)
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

    private func previewSticker(_ key: String, retaining shown: String) -> Value {
        previewFrames = previewFrames.filter { $0.key == shown || $0.key == key }
        guard let frame = previewFrames[key] ?? screen?.stickerFiles.file(key).flatMap({ EmojiFrames.register(file: $0, context: context) }) else { return .null }
        previewFrames[key] = frame
        return ["key": .string(frame.key), "tintable": .bool(frame.tintable), "still": .bool(frame.kind == .stillImage)]
    }

    private func send(_ kind: String, event: String, file: TelegramMediaFile) {
        guard let screen else { return }
        let size = file.dimensions?.size
        var fields: [String: Value] = [
            "event": .string(event),
            "file": [
                "key": .string(screen.stickerFiles.register(file)),
                "width": size.map { .double(Double($0.width)) } ?? .null,
                "height": size.map { .double(Double($0.height)) } ?? .null,
            ],
        ]
        if event == "premium" {
            premiumSticker = EmojiFrames.register(file: file, context: context)
            premiumEffect = EmojiFrames.registerEffect(of: file, engine: context.engine)
            let dimensions = { (size: CGSize?) -> Value in
                size.map { ["width": .double(Double($0.width)), "height": .double(Double($0.height))] } ?? .null
            }
            fields["preview"] = [
                "sticker": premiumSticker.map { ["key": .string($0.key), "tintable": .bool($0.tintable), "still": .bool($0.kind == .stillImage)] } ?? .null,
                "effect": premiumEffect.map { .string($0.key) } ?? .null,
                "dark": .bool(theme.colors.isDark),
                "stickerDimensions": dimensions(size),
                "effectDimensions": dimensions(file.premiumEffect?.dimensions.size),
            ]
        }
        pickerChanged[kind]?(.record(fields))
    }

    func set(_ still: LoomRecord) {
        let number = { (key: String) in CGFloat(still[key]?.asDouble ?? 0) }
        let background: MediaObjectToAvatar.Background
        if let wallpaper = patterns[still["pattern"]?.text ?? ""] {
            background = .pattern(wallpaper, avatarPatternPalette(dark: still["dark"]?.isTruthy == true))
        } else {
            background = .colors(still["colors"]?.asList?.compactMap(\.asInt) ?? [])
        }
        let object = MediaObjectToAvatar(context: context, background: background, zoom: number("scale"), offset: CGPoint(x: number("x"), y: number("y")))
        guard let file = screen?.stickerFiles.file(still["file"]?.text ?? "") else {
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
