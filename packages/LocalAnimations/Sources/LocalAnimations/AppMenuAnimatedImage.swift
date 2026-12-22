import SwiftSignalKit
import Foundation
import TelegramCore
import Postbox
import LottiePlayer
import TelegramContext
import TelegramTheme
import LoomUI
import TelegramUtils

public typealias MenuAnimation = LocalAnimatedSticker

public final class MenuRemoteAnimation {
    private let fetch = DisposableSet()
    private let player = LottieLayerPlayer(frame: CGRect(origin: .zero, size: menuIconSize))
    private let slot = LoomLayerSlot()

    public init(_ context: any AccountContextProtocol, file: TelegramMediaFile, bot: Peer, thumb: LocalAnimatedSticker) {
        let box = context.account.postbox.mediaBox
        slot.view.frame = player.layer.frame
        slot.view.layer?.addSublayer(player.layer)
        if let peer = PeerReference(bot) {
            fetch.add(fetchedMediaResource(mediaBox: box, userLocation: .peer(bot.id), userContentType: .other, reference: .media(media: .attachBot(peer: peer, media: file), resource: file.resource)).start())
        }
        fetch.add((box.resourceData(file.resource, attemptSynchronously: true) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, let data = (value.complete ? value.read() : nil) ?? thumb.data else { return }
            let key = LottieAnimationEntryKey(key: .bundle("file_id_\(file.fileId)_\(data.hashValue)"), size: player.layer.frame.size)
            player.set(LottieAnimation(compressed: data, key: key, type: .lottie, cachePurpose: .none, playPolicy: .framesCount(1), maximumFps: 60, colors: [.init(keyPath: "", color: theme.colors.text)]), reset: true)
        }))
    }

    deinit { fetch.dispose() }

    public var row: LoomViewSlot {
        let row = LoomViewSlot(slot.view, owner: self)
        row.hitPolicy = .none
        var wasHot = false
        row.onUpdate = { [player] element in
            let hot = element.style.image.hasSuffix(":hot")
            defer { wasHot = hot }
            guard hot, !wasHot, !TelegramUtilsHooks.shared.isLite(.menu_animations), let animation = player.animation else { return }
            if animation.playPolicy == .framesCount(1) { player.set(animation.withUpdatedPolicy(.once)) }
            else { player.playAgain() }
        }
        return row
    }
}
