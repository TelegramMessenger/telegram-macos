import PlatformServices
import Foundation
import MiniAppSecurity
import SwiftSignalKit
import TelegramContext
import TelegramCore
import InputDataUI; import FeatureNavigation
import InAppSettings
import TelegramUtils

final class BrowserEmojiStatusAction {
    typealias Failure = MiniAppEmojiStatusParameters.Failure
    typealias Parameters = MiniAppEmojiStatusParameters

    private enum Phase { case loading, prompt, applying, settings, finished }

    private final class Request: BrowserBotRequest<Phase, (Failure?) -> Void> {
        private let parameters: Parameters

        init(context: any AccountContextProtocol, bot: EnginePeer, parameters: Parameters, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (Failure?) -> Void, finished: @escaping (AnyObject) -> Void) {
            self.parameters = parameters
            super.init(context: context, bot: bot, window: window, canPresent: canPresent, phase: .loading, terminalPhase: .finished, completion: completion, finished: finished)
        }

        private func finish(_ error: Failure?, openPremium: Bool = false) {
            finish { window in
                if openPremium {
                    context.showPremium(in: window)
                } else if error == nil {
                    LoomAppUI.toast(L.emoji.contextSetStatusSuccess, for: window)
                }
                guard !cancelled, canPresent() else { return }
                completion(error)
            }
        }

        func start() {
            guard isCurrent(.loading), let window else { return }
            startStep(.loading, signal: {
                let fileId = self.parameters.fileId
                let signal = self.context.engine.stickers.resolveInlineStickers(fileIds: [fileId])
                |> map { $0[fileId] }
                |> take(1)
                |> deliverOnMainQueue
                |> afterDisposed { [weak self] in
                    Queue.mainQueue().justDispatch { [weak self] in
                        guard let self, self.isCurrent(.loading) else { return }
                        self.finish(.userDeclined)
                    }
                }
                return pendingToast(signal, for: window)
            }, next: { [weak self] file in
                guard let self else { return }
                guard let file, file.fileId.id == self.parameters.fileId, file.isCustomEmoji else {
                    self.finish(.invalidEmoji)
                    return
                }
                self.askPermission(file)
            }, empty: { [weak self] in self?.finish(.invalidEmoji) })
        }

        private func askPermission(_ file: TelegramMediaFile) {
            guard isCurrent(.loading), let window else { return }
            phase = .prompt
            let frame = EmojiFrames.register(file: file, context: context)
            guard let modal = LoomScreens.modal("webapp.emojiset", context: context, state: [
                "botId": .string(String(bot.id.toInt64())), "accountId": .string(String(context.peerId.toInt64())),
                "emojiKey": .string(frame?.key ?? ""),
                "tintEmoji": .bool(file.paintToText || isDefaultStatusesPackId(file.emojiReference)),
                "stillEmoji": .bool(context.isLite(.emoji)),
            ], onResult: { [weak self, frame] result in
                withExtendedLifetime(frame) {}
                guard let self, self.isCurrent(.prompt) else { return }
                if result == .bool(true) { self.apply(file) }
                else { self.finish(.userDeclined) }
            }) else {
                finish(.userDeclined)
                return
            }
            guard isCurrent(.prompt) else {
                modal.close()
                return
            }
            dismissPrompt = { [weak modal] in modal?.close() }
            LoomScreens.present(modal, for: window)
        }

        private func apply(_ file: TelegramMediaFile) {
            guard isCurrent(.prompt) else { return }
            guard context.isPremium else {
                finish(.userDeclined, openPremium: true)
                return
            }
            let expirationDate: Int32?
            switch parameters.expirationDate(timestamp: context.timestamp) {
            case let .success(date): expirationDate = date
            case let .failure(error): finish(error); return
            }
            startStep(.applying, signal: {
                self.context.engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: expirationDate) |> deliverOnMainQueue
            }, error: { [weak self] _ in self?.finish(.serverError) }, completed: { [weak self] in self?.updateSettings() })
        }

        private func updateSettings() {
            startStep(.settings, signal: {
                updateSomeSettingsInteractively(engine: self.context.engine) { current in
                    var current = current
                    current.focusIntentStatusFallback = nil
                    current.focusIntentStatusEnabled = false
                    return current
                } |> deliverOnMainQueue
            }, completed: { [weak self] in self?.finish(nil) })
        }
    }

    private var request: Request?
    var isPending: Bool { request != nil }

    func open(context: any AccountContextProtocol, bot: EnginePeer, parameters: Parameters, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (Failure?) -> Void) {
        BrowserPageRequestSlot.begin(self, at: \.request, canPresent: canPresent) { finished in
            Request(context: context, bot: bot, parameters: parameters, window: window, canPresent: canPresent, completion: completion, finished: finished)
        }?.start()
    }

    func reset() { BrowserPageRequestSlot.remove(&request)?.cancel() }
    deinit { request?.cancel() }
}
