import ChatCore; import LoomSignalBridge
import PlatformServices
import Foundation
import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InlineText
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI

struct StoryLiveStreamStarConfig {
    let period: Int
    let length: Int
    let emojis: Int

    static let tiers: [(minimum: Int64, config: Self)] = [
        (10_000, .init(period: 3600, length: 400, emojis: 20)),
        (2_000, .init(period: 1800, length: 280, emojis: 10)),
        (500, .init(period: 900, length: 200, emojis: 7)),
        (250, .init(period: 600, length: 150, emojis: 4)),
        (100, .init(period: 300, length: 110, emojis: 3)),
        (50, .init(period: 120, length: 80, emojis: 2)),
        (10, .init(period: 60, length: 60, emojis: 1)),
    ]
    static let fallback = Self(period: 30, length: 30, emojis: 0)
}

func getEffectiveStarConfig(for value: Int64) -> StoryLiveStreamStarConfig {
    StoryLiveStreamStarConfig.tiers.first { value >= $0.minimum }?.config ?? .fallback
}

struct StoryStreamBodyText {
    let layout: LoomHostTextLayout
    let registrations: [FrameSourceRegistration]
    let ink: PlatformColor?

    init?(content: LoomCaptionContent, width: CGFloat, cutout: CGSize?, context: any AccountContextProtocol) {
        var frames: [FrameSourceRegistration] = []
        var ink: PlatformColor?
        let emojis = content.marks.compactMap { mark -> LoomCaptionBody.Emoji? in
            guard let emoji = (mark.value as? InlineStickerItem)?.customEmojiAttribute else { return nil }
            return .init(range: mark.range) { _, color in
                guard let frame = EmojiFrames.register(fileId: emoji.fileId, file: emoji.file, context: context) else { return nil }
                frames.append(frame.registration)
                ink = emoji.color ?? color.map { PlatformColor($0) } ?? theme.colors.text
                return frame.source(.onceEnd, still: context.isLite(.emoji) || Platform.current.accessibility.reduceMotion) + ":rate=30:tint"
            }
        }
        let text = presentation.colors.text
        guard let body = LoomCaptionBody(content: content, width: width, cutout: cutout,
                                         style: .init(font: .normal(.text), color: text.cgColor, spoilerColor: text.withAlphaComponent(1).cgColor),
                                         ruler: .native, emojis: emojis, chrome: { blocks, size in
                                             CaptionBlocksInk(blocks: blocks, size: size).map { chrome in
                                                 { chrome.ink.draw(in: $0, dirtyRect: $0.boundingBoxOfClipPath, flipped: true) }
                                             }
                                         }) else { return nil }
        layout = body.layout
        registrations = frames
        self.ink = ink
    }
}

final class StoryStreamMessages {
    let screen: LoomEmbeddedScreen
    private let session: StoryStreamSession
    private var arguments: StoryArguments
    private let filterDisposable = MetaDisposable()

    init?(frame: CGRect, arguments: StoryArguments) {
        let context = arguments.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let session = StoryStreamSession(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "stories.stream.messages", bundle: .module), environment: environment, account: context as AnyObject, frame: frame, libraries: LoomLibraries([]), images: session.images.source, hostTextRegistry: session.registry) else { return nil }
        self.arguments = arguments
        self.screen = screen
        self.session = session
        screen.view.layer?.masksToBounds = false
        screen.view.passesThroughUnpainted = true
        screen.onEvent = { [weak self] name, arguments in
            self?.handle(name, arguments)
        }
        applyContentFilter()
        filterDisposable.set(presentationThemeSignal.start(next: { [weak self] _ in
            self?.applyContentFilter()
        }))
    }

    deinit {
        filterDisposable.dispose()
    }

    func leave(animated: Bool) {
        guard animated else { return screen.view.removeFromSuperview() }
        screen.onEvent = { [self] name, _ in
            guard name == "left" else { return }
            screen.view.removeFromSuperview()
            screen.onEvent = nil
        }
        screen.handle("leave")
    }

    private func applyContentFilter() {
        let loom = screen.view
        let filter = presentation.hostTextContentFilter
        guard loom.theme.hostTextContentFilter?.id != filter?.id else { return }
        loom.performPresentationUpdate {
            loom.theme.hostTextContentFilter = filter
            loom.updateNow()
        }
    }

    private func handle(_ name: String, _ values: [Value]) {
        guard let id = values.first?.text else { return }
        switch name {
        case "menu", "avatar":
            showMenu(id: id)
        case "focus":
            if let message = session.target(id: id)?.message {
                focus(message)
            }
        default:
            break
        }
    }

    private func focus(_ message: GroupCallMessagesContext.Message) {
        guard let id = session.rowId(of: message) else { return }
        if screen.view.reveal(id: id, animated: true, flash: false) {
            _ = screen.handle("flashRow", [.string(id), .double(PlatformClock.now)])
        }
    }

    private func showMenu(id: String) {
        guard let target = session.target(id: id), let event = Platform.current.input.currentEvent ?? (screen.view.menuEvent as LoomInputEvent?)?.platformEvent else { return }
        let message = target.message
        let text = target.text
        let arguments = self.arguments
        let context = arguments.context
        let presentation = arguments.interaction.presentation
        let data: Value = .record([
            "author": message.author.map { .string($0._asPeer().displayTitle) } ?? .null,
            "hasText": .bool(!(text?.string ?? "").trimmingTrailingSpaces().isEmpty),
            "full": .bool(target.full),
            "admin": .bool(presentation.mediaCall?.state?.canManageCall == true),
            "ownStory": .bool(presentation.entryId == context.peerId),
            "account": .bool(message.author?.id == context.peerId),
            "sendAs": .bool(presentation.mediaCall?.state?.sendAs.contains { $0.peer.id == message.author?.id } == true)
        ])
        let items = LoomMenuHost.items(StoryViewerLoomMenus.name, bundle: .module, data: data, handler: "message", custom: { fields in
            guard fields["custom"]?.text == "avatar", let peer = message.author,
                  let item = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer) ?? nil else { return [] }
            return [item]
        }) { [weak self, weak arguments] action in
            switch action.text {
            case "profile":
                if let peer = message.author { arguments?.actions?.openPeerInfo(peer.id, nil) }
            case "copy":
                if self?.screen.view.window is HandlerWindow {
                    if let text, let copy = text.copy(NSRange(location: 0, length: text.length), trims: false, linkURL: { ($0 as? inAppLink)?.copied }) {
                        copyToClipboard(copy.state)
                    }
                    arguments?.actions?.notice("linkCopied")
                }
            case "delete", "deleteMine":
                arguments?.actions?.deleteMessage(message, action.text == "deleteMine")
            default:
                break
            }
        }
        if !items.isEmpty {
            LoomMenuHost.present(items, event: event, for: screen.view, presentation: darkAppearance.colors)
        }
    }

    func update(state: GroupCallMessagesContext.State, hidden: Bool, arguments: StoryArguments, animated: Bool) {
        self.arguments = arguments
        var scroll = false
        withoutLayerActions(unless: animated) {
            scroll = session.update(screen, state: state, arguments: arguments, hidden: hidden, animated: animated)
        }
        if scroll, let list = screen.view.element(id: "ssm.scroll") {
            screen.view.scroll(list, toOffset: list.maxScrollOffset, animated: animated)
        }
    }
}
