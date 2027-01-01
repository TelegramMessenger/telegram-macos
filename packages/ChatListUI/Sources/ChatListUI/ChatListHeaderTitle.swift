import Foundation
import ChatModeTypes
import PlatformServices; import FoundationUtils
import TelegramCore
import TelegramContext
import InputDataUI
import TelegramUtils
import FeatureNavigation
import LoomApp
import LoomUI

final class ChatListHeaderTitle {
    private static let flight = try? LoomScreenSource.bundled(id: "chatlist.status.flight", bundle: .module).bundledDocument()
    weak var screen: LoomEmbeddedScreen?
    private var peer: EnginePeer?
    private var liteEmoji = false
    private var badgeGeneration = 0
    private weak var effectPanel: PlatformAuxiliaryWindow?

    deinit {
        closeEffectPanel()
    }

    func facts(_ text: String) -> Value {
        .record(["text": .string(text), "status": .bool(peer != nil), "liteEmoji": .bool(liteEmoji),
                 "nameMarks": peer.map { .record(LoomPeerRecord.marks($0._asPeer())) } ?? .null])
    }

    func updateStatus(_ peer: EnginePeer?, context: any AccountContextProtocol) {
        let previous = self.peer
        self.peer = peer
        guard let peer else {
            badgeGeneration += 1
            _ = screen?.handle("statusFlight", [.bool(false)])
            closeEffectPanel()
            return
        }
        liteEmoji = context.isLite(.emoji)
        if previous?.id != peer.id || previous?.emojiStatus?.fileId != peer.emojiStatus?.fileId {
            badgeGeneration += 1
            _ = screen?.handle("statusFlight", [.bool(false)])
        }
        if previous != nil, let interactive = (context as? ReactionsContextProviding)?.reactions.interactiveStatus, let fileId = interactive.fileId,
           fileId == peer.emojiStatus?.fileId, !context.isLite(.emoji_effects),
           let view = screen?.platformView, let frame = view.pageRect(id: "header-status") {
            playAnimation(fileId, from: interactive.rect, to: view.convert(frame, to: nil), context: context)
        }
    }

    private func closeEffectPanel() {
        effectPanel?.owner = nil
        effectPanel?.hide()
        effectPanel = nil
    }

    private func playAnimation(_ fileId: Int64, from source: NSRect?, to target: NSRect, context: any AccountContextProtocol) {
        badgeGeneration += 1
        let generation = badgeGeneration
        _ = screen?.handle("statusFlight", [.bool(true)])
        let play: () -> Void = { [weak self] in
            guard let self, self.badgeGeneration == generation else { return }
            _ = self.screen?.handle("statusFlight", [.bool(false)])
            guard let view = self.screen?.platformView, let window = view.hostWindow, let frame = view.pageRect(id: "header-status") else { return }
            self.effectPanel = FeatureSceneEffectsHooks.playReaction(fileId, size: CGSize(width: 160, height: 120), over: view.convert(frame, to: nil), in: window, context: context)
        }
        if let source, let flight = Self.flight, let overlay = screen?.platformView.presentWindowOverlay(flight, trust: .app) {
            overlay.view.onEmit = { [weak overlay] (_: String, _: [Value]) in
                DispatchQueue.main.async {
                    overlay?.close()
                    play()
                    Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                }
            }
            let places = [source, target].map { overlay.view.rect($0, fromHost: nil) }
            _ = overlay.view.handle("fly", [.string(String(fileId))] + places.map { .list([$0.minX, $0.minY, $0.width, $0.height].map { .double(Double($0)) }) })
        } else {
            play()
        }
    }
}
