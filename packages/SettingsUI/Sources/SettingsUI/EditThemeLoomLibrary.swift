import AlertsUI
import ChatHistoryModel
import Cocoa
import ColorPalette
import FilePanels
import FoundationUtils
import ImageIO
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import ThemeSettings

enum EditThemeLoomLibrary {
    struct Editor {
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let measure: LoomNativeControlMeasure
    }

    static func make(context: any AccountContextProtocol, telegramTheme: TelegramTheme, presentation: TelegramPresentationTheme, environment: LoomUIEnvironment) -> Editor {
        let draft = EditThemeDraft(context: context, telegramTheme: telegramTheme, presentation: presentation)
        let libraries = LoomLibraries([LoomTelegramLibraries.editTheme])
        libraries.implementSource("editTheme.state") { _, _, update in
            draft.active = true
            let subscription = draft.state.get().start(next: update)
            return {
                subscription.dispose()
                draft.active = false
                draft.operation.set(nil)
            }
        }
        libraries.implementSource("editTheme.checkSlug") { args, _, update in
            guard let slug = args.first?.asString else {
                update(.null)
                return {}
            }
            var cancelled = false
            let report: (String) -> Void = { status in
                if !cancelled {
                    update(.record(["slug": .string(slug), "status": .string(status)]))
                }
            }
            update(.null)
            let request = (getTheme(account: context.account, slug: slug)
                |> deliverOnMainQueue
                |> delay(0.2, queue: .mainQueue())).start(next: { _ in
                    report("taken")
                }, error: { error in
                    report(error == .slugInvalid ? "invalid" : "")
                })
            return {
                cancelled = true
                request.dispose()
            }
        }
        libraries.implementAction("editTheme.choosePalette") { args, call in
            draft.choosePalette(event: args[0].text, call: call)
        }
        libraries.implementAction("editTheme.save") { args, call in
            draft.save(title: args[1].text, slug: args[2].text, event: args[0].text, call: call)
        }

        let resolver = environment.resolver
        let previewEnvironment = LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var ui = environment.refresh()
            ui.theme.wallpaperProvider = { [weak draft] in
                (draft?.wallpaperMode(), AnimatedGradientBackgroundView.sharedPhase)
            }
            return ui
        }
        return Editor(environment: previewEnvironment, libraries: libraries, media: { element, _ in
            guard draft.isPreview(element) else { return nil }
            return draft.preview?.makeControl()
        }, measure: { element, width in
            guard draft.isPreview(element), width.isFinite, width > 0, let preview = draft.preview else { return nil }
            return CGSize(width: width, height: preview.height(width: width))
        })
    }
}

private final class EditThemeDraft {
    private let context: any AccountContextProtocol
    private let telegramTheme: TelegramTheme
    private let originalPresentation: TelegramPresentationTheme
    let preview: AppearanceDrawnPreview?
    private var presentation: TelegramPresentationTheme
    private var revision = 0
    let state: ValuePromise<Value>
    let operation = MetaDisposable()
    var active = false

    init(context: any AccountContextProtocol, telegramTheme: TelegramTheme, presentation: TelegramPresentationTheme) {
        self.context = context
        self.telegramTheme = telegramTheme
        self.originalPresentation = presentation
        self.presentation = presentation
        self.preview = SettingsHooks.shared.makeEditThemeChatPreview(context)
        self.state = ValuePromise(.null, ignoreRepeated: true)
        preview?.update(entries: editThemePreviewEntries(presentation), presentation: presentation)
        publish()
    }

    deinit {
        operation.dispose()
    }

    private func publish() {
        let colors = presentation.colors
        state.set(.record([
            "ready": .bool(true),
            "title": .string(telegramTheme.title),
            "slug": .string(telegramTheme.slug),
            "prefix": .string(context.meUrlPrefix + "addtheme/"),
            "hasFile": .bool(telegramTheme.file != nil),
            "revision": .int(revision),
            "dark": .bool(colors.isDark)
        ]))
    }

    func wallpaperMode() -> LoomWallpaperMode {
        switch presentation.controllerBackgroundMode {
        case let .color(color):
            return .color(color.cgColor)
        case let .gradient(colors, rotation):
            return .gradient(colors.map(\.cgColor), rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation, _):
            if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                return .pattern(cgImage, size: image.size, colors: (colors ?? []).map(\.cgColor), intensity: CGFloat(intensity ?? 50), rotation: CGFloat(rotation ?? 0))
            }
        case .plain, .tiled:
            break
        }
        return .color(presentation.colors.background.cgColor)
    }

    func isPreview(_ element: Element) -> Bool {
        element.style.image.hasPrefix("editThemePreview:")
    }

    func choosePalette(event: String, call: LoomCall) {
        filePanel(with: ["palette"], allowMultiple: false, for: context.window, completion: { [weak self] paths in
            guard let self, active else { return }
            guard let path = paths?.first else {
                call.send(event, [.string("cancelled")])
                return
            }
            guard let palette = importPalette(path) else {
                call.send(event, [.string("generic")])
                return
            }
            let updated = presentation.withUpdatedColors(palette)
            if palette.wallpaper == presentation.colors.wallpaper {
                apply(updated)
                call.send(event, [.string("applied")])
                return
            }
            guard case let .url(url) = palette.wallpaper else {
                let wallpaper = palette.wallpaper.wallpaper
                apply(updated.withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: AssociatedWallpaper(cloud: nil, wallpaper: wallpaper))))
                call.send(event, [.string("applied")])
                return
            }
            guard case let .wallpaper(_, _, preview) = AppActions.perform(.settingsInAppLink, context, url as NSString) ?? .other,
                  case let .slug(slug, settings) = preview else {
                call.send(event, [.string("generic")])
                return
            }

            let postbox = context.account.postbox
            let wallpaper: Signal<ThemeWallpaper, NoError> = getWallpaper(network: context.account.network, slug: slug)
            |> mapToSignal { cloud in
                moveWallpaperToCache(postbox: postbox, wallpaper: Wallpaper(cloud).withUpdatedSettings(settings))
                |> map { ThemeWallpaper(wallpaper: $0, associated: AssociatedWallpaper(cloud: cloud, wallpaper: $0)) }
                |> castError(GetWallpaperError.self)
            }
            |> `catch` { _ in
                .single(ThemeWallpaper(wallpaper: .none, associated: AssociatedWallpaper(cloud: nil, wallpaper: .none)))
            }
            run(wallpaper, event: event, call: call, success: "applied", result: { [weak self] wallpaper in
                self?.apply(updated.withUpdatedWallpaper(wallpaper))
            }, failure: { _ in "generic" })
        })
    }

    private func apply(_ presentation: TelegramPresentationTheme) {
        self.presentation = presentation
        preview?.update(entries: editThemePreviewEntries(presentation), presentation: presentation)
        self.revision += 1
        publish()
    }

    func save(title: String, slug: String, event: String, call: LoomCall) {
        let presentation = self.presentation
        var resource: MediaResource?
        var thumbnailData: Data?
        var file: URL?
        if telegramTheme.file == nil || originalPresentation.colors != presentation.colors || originalPresentation.wallpaper != presentation.wallpaper {
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString).appendingPathExtension("palette")
            do {
                try presentation.colors.withUpdatedName(title).toString.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                call.send(event, [.string("generic")])
                return
            }
            file = url
            resource = LocalFileReferenceMediaResource(localFilePath: url.path, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true, size: fileSize(url.path))
            let preview = SettingsHooks.shared.generateThemePreview(presentation.colors, presentation.wallpaper.wallpaper, presentation.backgroundMode)
            if let buffer = CFDataCreateMutable(nil, 0), let destination = CGImageDestinationCreateWithData(buffer, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, preview, nil)
                if CGImageDestinationFinalize(destination) { thumbnailData = buffer as Data }
            }
        }

        let accountManager = context.sharedContext.accountManager
        let request = updateTheme(account: context.account, accountManager: accountManager, theme: telegramTheme, title: title, slug: slug, resource: resource, thumbnailData: thumbnailData, settings: nil)
        |> mapToSignal { result -> Signal<TelegramTheme, CreateThemeError> in
            guard case let .result(updated) = result else { return .complete() }
            return .single(updated)
        }
        |> take(1)
        |> mapToSignal { [telegramTheme, originalPresentation] updated -> Signal<Void, CreateThemeError> in
            updateThemeInteractivetly(accountManager: accountManager, f: { settings in
                guard settings.cloudTheme?.id == telegramTheme.id else { return settings }
                let wallpaper = presentation.wallpaper
                let cloud = DefaultCloudTheme(cloud: updated, palette: presentation.colors, wallpaper: AssociatedWallpaper(cloud: wallpaper.associated?.cloud, wallpaper: wallpaper.wallpaper))
                let defaultTheme = DefaultTheme(local: presentation.colors.parent, cloud: cloud)
                let isDark = originalPresentation.colors.isDark
                let updatedSettings = settings.withUpdatedCloudTheme(updated).withUpdatedPalette(presentation.colors)
                return (isDark ? updatedSettings.withUpdatedDefaultDark(defaultTheme) : updatedSettings.withUpdatedDefaultDay(defaultTheme))
                    .withUpdatedDefaultIsDark(isDark)
            })
            |> castError(CreateThemeError.self)
        }
        |> afterDisposed {
            if let file { try? FileManager.default.removeItem(at: file) }
        }

        run(request, event: event, call: call, success: "saved", delaySuccess: 0.2, result: { _ in }, failure: { error in
            switch error {
            case .slugOccupied: return "taken"
            case .slugInvalid: return "invalid"
            case .generic: return "generic"
            }
        })
    }

    private func run<Result, Failure>(_ signal: Signal<Result, Failure>, event: String, call: LoomCall, success: String, delaySuccess: Double = 0, result: @escaping (Result) -> Void, failure: @escaping (Failure) -> String) {
        var replied = false
        let reply: (String) -> Void = { [weak self] status in
            guard !replied else { return }
            replied = true
            guard self?.active == true else { return }
            call.send(event, [.string(status)])
        }

        let tracked = signal |> afterDisposed {
            DispatchQueue.main.async { reply("cancelled") }
        }
        operation.set(showModalProgress(signal: tracked, for: context.window).start(next: { value in
            guard !replied else { return }
            result(value)
            if delaySuccess > 0 {
                replied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + delaySuccess) { [weak self] in
                    if self?.active == true { call.send(event, [.string(success)]) }
                }
            } else {
                reply(success)
            }
        }, error: { error in
            reply(failure(error))
        }))
    }
}

public func showEditThemeModalController(context: any AccountContextProtocol, theme telegramTheme: TelegramTheme) {
    func present(_ presentation: TelegramPresentationTheme) {
        if let controller = EditThemeController(context: context, telegramTheme: telegramTheme, presentation: presentation) {
            showModal(with: controller, for: context.window)
        }
    }
    if let file = telegramTheme.file, telegramTheme != theme.cloudTheme {
        let fetch = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource)).start()
        let signal = loadCloudPaletteAndWallpaper(context: context, file: file) |> afterDisposed { fetch.dispose() }
        _ = showModalProgress(signal: signal, for: context.window).start(next: { data in
            if let (palette, wallpaper, cloudWallpaper) = data {
                present(theme.withUpdatedColors(palette).withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper, associated: AssociatedWallpaper(cloud: cloudWallpaper, wallpaper: wallpaper))))
            } else {
                alert(for: context.window, info: L.unscoped.unknownError)
            }
        })
    } else {
        present(theme)
    }
}

func editThemePreviewEntries(_ presentation: TelegramPresentationTheme) -> [ChatHistoryEntry] {
    func previewUser(_ id: Int64, _ name: String) -> TelegramUser {
        TelegramUser(
            id: PeerId(id), accessHash: nil, firstName: name, lastName: "", username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil
        )
    }

    let replyTime: Int32 = 60 * 22 + 60 * 60 * 18
    let incomingTime: Int32 = 60 * 20 + 60 * 60 * 18
    let firstUser = previewUser(1, L.appearanceSettings.chatPreviewUserName1)
    let secondUser = previewUser(2, L.appearanceSettings.chatPreviewUserName2)
    let peers = SimpleDictionary<PeerId, Peer>([firstUser.id: firstUser, secondUser.id: secondUser])
    let reply = Message(
        stableId: 2, stableVersion: 0, id: MessageId(peerId: firstUser.id, namespace: 0, id: 1),
        globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: replyTime,
        flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: firstUser,
        text: L.appearanceSettings.chatPreviewZeroText, attributes: [], media: [], peers: peers,
        associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
        associatedThreadInfo: nil, associatedStories: [:]
    )
    let incoming = Message(
        stableId: 0, stableVersion: 0, id: MessageId(peerId: firstUser.id, namespace: 0, id: 0),
        globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: incomingTime,
        flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: secondUser,
        text: L.appearanceSettings.chatPreviewFirstText,
        attributes: [ReplyMessageAttribute(messageId: reply.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)],
        media: [], peers: peers, associatedMessages: SimpleDictionary([reply.id: reply]), associatedMessageIds: [],
        associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
    )
    let outgoing = Message(
        stableId: 1, stableVersion: 0, id: MessageId(peerId: firstUser.id, namespace: 0, id: 1),
        globallyUniqueId: 0, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: replyTime,
        flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: firstUser,
        text: L.appearanceSettings.chatPreviewSecondText, attributes: [], media: [], peers: peers,
        associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
        associatedThreadInfo: nil, associatedStories: [:]
    )
    return [incoming, outgoing].map { message in
        .MessageEntry(
            message, MessageIndex(message), true, presentation.bubbled ? .bubble : .list,
            .Full(rank: nil, rankType: .none, header: .normal), nil,
            ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings)
        )
    }
}
