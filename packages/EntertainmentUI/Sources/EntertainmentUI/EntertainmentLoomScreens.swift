import AppAnalytics
import Postbox
import Foundation
import InputDataUI
import LoomAppKit
import LoomTelegram
import TelegramContext
import SwiftSignalKit
import TelegramCore

public enum EntertainmentLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("stickers.set", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            let sources: [StickerPackPreviewSource]
            if let emoji: StickerPackReference = args.native("emoji") { sources = [.emoji(emoji)] }
            else if let references: [StickerPackPreviewSource] = args.native("references") { sources = references }
            else { return nil }
            let picker = StickerSetMedia(context, args.native("peerId"), sources, args.native("analyticsContext"))
            return LoomScreenConfiguration(state: ["emoji": .bool(picker.emoji), "linkPrefix": .string(context.meUrlPrefix)],
                libraries: LoomTelegramLibraries.mediaPicker(peek: picker.peek, commit: picker.commit), layers: picker.layer,
                configure: { _ = ($0 as? LoomScreenModal)?.screen.hostObject("stickerMedia") { picker } })
        }
        LoomScreenRegistry.registerScreen("entertainment.gifs", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let mode: EntertainmentViewControllerMode = arguments.native("mode"),
                  let chat: StickersPanelChat = arguments.native("chat") else { return nil }
            let media = PickerMediaSession(chat: chat)
            let inset: CGFloat = arguments.native("bottomInset") ?? 0
            return LoomScreenConfiguration(state: ["mode": .string(mode.rawValue), "bottomInset": .int(Int(inset))], media: media.playback(context: context), configure: { presentable in
                guard let controller = presentable as? LoomScreenController else { return }
                media.attach(to: controller, context: context)
                controller.barHeight = 0
                controller._frameRect = NSMakeRect(0, 0, 350, 350)
            })
        }
        LoomScreenRegistry.registerScreen("stickers.packtitle", bundle: .module, requiresAccount: true) { _, arguments in
            guard let analytics: AnalyticsContext = arguments.native("analytics"), let title: String = arguments.native("title") else { return nil }
            let journey: AnalyticsStickerJourney? = arguments.native("journey")
            let submit: ((String) -> Signal<Bool, NoError>)? = arguments.native("submit")
            let presentation = analytics.beginPresentation()
            var resolved = false
            let requests = LoomTelegramLibraries.requests { command, args, call in
                guard command == "submit", let name = args.first?.asString else { return call.fail("invalid") }
                resolved = true
                journey?.nameAccepted()
                guard let submit else { return call.reply(.null) }
                call.complete(submit(name) |> take(1) |> castError(Void.self) |> mapToSignal { accepted -> Signal<Void, Void> in
                    accepted ? .single(()) : .fail(())
                })
            }
            return LoomScreenConfiguration(title: title, libraries: requests, modal: { screen, interactions, size in
                let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
                screen.analyticsContext = analytics
                modal.analyticsContext = analytics
                screen.onEvent = { event, _ in
                    if event == "titleBlocked" { journey?.blocked(.emptyName) }
                    if event == "titleCancelled" { resolved = true; journey?.cancelNaming() }
                }
                return modal
            }, onClose: {
                if !resolved { journey?.endInteraction() }
                presentation.end()
            })
        }
        LoomScreenRegistry.registerScreen("premium.status", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let peer: TelegramUser? = arguments.native("peer"), reaction: ((TelegramMediaFile) -> Void)? = arguments.native("reactionCallback")
            guard peer != nil || reaction != nil else { return nil }
            let pick: EmojiMedia.Selection = arguments.native("callback") ?? { file, gift, timeout, rect in
                if let reaction { reaction(file) } else if let peer { context.reactions.setStatus(file, peer: peer, timestamp: context.timestamp, timeout: timeout, fromRect: rect, starGift: gift) }
            }
            return EmojiMedia(context, selected: peer.map { $0.emojiStatus?.fileId ?? 0 }).configuration(pick)
        }
    }
}
