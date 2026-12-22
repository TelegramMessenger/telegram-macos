import ChatModeTypes
import ChatPermissions
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils

public final class PickerMediaSession: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    private let chat: StickersPanelChat
    private let lifecycle = EmojiesDataLifecycle()
    private var requests = DisposableDict<String>()
    private var feeds: [String: [String: TelegramMediaFile]] = [:]
    private var menu: (String, TelegramMediaFile)?
    private var drag: (String, TelegramMediaFile)?

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let chat: StickersPanelChat = arguments.native("chat") else { return nil }
        (self.context, self.chat) = (context, chat)
    }

    deinit {
        requests.dispose()
        lifecycle.invalidate()
    }

    public var binding: ((String) -> TelegramMediaFile?, (String, [String: TelegramMediaFile], Bool) -> Void, (String, Disposable?) -> Void, () -> (Int32, Bool)?) {
        (file, { [weak self] key, files, replace in
            if replace { self?.feeds[key] = files }
            else { self?.feeds[key, default: [:]].merge(files) { _, new in new } }
        }, request, { [weak chat] in
            guard let interaction = chat?.chatInteraction else { return nil }
            return bannedPermission(from: interaction.presentationPeer, for: .banSendGifs, cachedData: interaction.presentationCachedData)
        })
    }

    private func request(_ key: String, _ task: Disposable?) {
        if key.isEmpty {
            requests.dispose()
            requests = DisposableDict()
        } else {
            requests.set(task, forKey: key)
            if task == nil { feeds[key] = nil }
        }
    }

    private func file(_ id: String) -> TelegramMediaFile? {
        for files in feeds.values {
            if let file = files[id] { return file }
        }
        if menu?.0 == id { return menu?.1 }
        return drag?.0 == id ? drag?.1 : nil
    }

    private func media(_ name: String) -> TelegramMediaFile? {
        name.hasPrefix("gif:") ? file(String(name.dropFirst(4))) : nil
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [weak self] element, _ in
            guard let self else { return nil }
            return media(element.style.image).map { AnimationPlayback(context: self.context, file: $0) }
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen._frameRect = NSMakeRect(0, 0, 350, 350)
        lifecycle.attach(release: { [weak self, weak screen] in
            self?.request("", nil)
            self?.feeds.removeAll()
            self?.menu = nil
            self?.drag = nil
            screen?.set("released", true)
        }, rebuild: { [weak self, weak screen] in
            screen?.set("released", false)
            DispatchQueue.main.async { [weak self] in self?.lifecycle.didApplyTransition() }
        })
        screen.onEvent = { [weak self, weak screen] event, args in
            guard let self, let screen, let view = screen.loomView else { return }
            let id = args.first?.text ?? ""
            switch event {
            case "visibility": lifecycle.visibility(id)
            case "retainMedia":
                let retained = Set(args.first?.asList?.map(\.text) ?? [])
                feeds = feeds.filter { retained.contains($0.key) }
            case "pinMenu": menu = file(id).map { (id, $0) }
            case "closePicker": chat.interactions?.close()
            case "scrollToTop": screen.pageScrollToTop(animated: true, completion: { _ in })
            case "sendMedia":
                guard args.count == 3, let file = file(id) else { screen.handle("sent", [false]); return }
                let cell = view.element(id: id).flatMap { view.nativeView(for: $0) }
                if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
                    showSlowModeTimeoutTooltip(slowMode, at: .init(view: cell ?? view, rect: (cell ?? view).bounds))
                    screen.handle("sent", [false])
                    return
                }
                let scheduled = args[2].isTruthy
                if !scheduled, let interaction = chat.chatInteraction, let cell {
                    EntertainmentUIHooks.shared.launchSendFlight(interaction, cell, cell.bounds, cell.layer, file.fileId)
                }
                chat.interactions?.sendGIF(file, args[1].isTruthy, scheduled)
                screen.handle("sent", [true])
            case "captionMedia":
                guard let file = file(id), let interaction = chat.chatInteraction,
                      let preview = LoomScreens.modal("media.preview_sender", context: context, native: ["appFile": file, "interaction": interaction]) else { return }
                LoomScreens.present(preview, for: context.window)
                screen.handle("captioned")
            case "saveAs":
                if let file = file(id) { saveAs(file, account: context.account) }
            case "peek":
                guard let window = screen.window else { return }
                let preview = PickerPressPreview(view: view, picker: .gif) { [weak self] in self?.media($0) }
                startModalPreviewHandle(preview, window: window, context: context)
            case "dragMedia":
                guard args.count == 2, let file = file(id), let dragItem = chat.interactions?.dragItem, let window = view.window else { return }
                let point = window.mouseLocationOutsideOfEventStream, ended = args[1].isTruthy
                drag = ended ? nil : (id, file)
                dragItem(.file(file), nil, ended ? .ended(point) : .moved(point))
            default: break
            }
        }
    }
}

private final class AnimationPlayback: EntertainmentHostedPageControl, LoomNativePlaybackControl {
    private let gif = GIFContainer()
    private let context: any AccountContextProtocol
    private let reference: FileMediaReference
    private var size: NSSize = .zero

    override var followsAncestorMotion: Bool { false }

    init(context: any AccountContextProtocol, file: TelegramMediaFile) {
        self.context = context
        reference = .savedGif(media: file)
        super.init(hosting: gif.player.slot.view)
    }

    func setPlayable(_ playable: Bool) { gif.setPlayable(playable) }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        gif.update(with: reference, size: size, context: context)
    }
}
