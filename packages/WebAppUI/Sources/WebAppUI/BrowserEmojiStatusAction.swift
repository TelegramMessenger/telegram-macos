import PlatformServices
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore
import Postbox
import InputDataUI; import FeatureNavigation
import InAppSettings

final class BrowserEmojiStatusAction {
    enum Failure: String, Error {
        case invalidEmoji = "SUGGESTED_EMOJI_INVALID"
        case invalidDuration = "DURATION_INVALID"
        case userDeclined = "USER_DECLINED"
        case serverError = "SERVER_ERROR"
        case unknownError = "UNKNOWN_ERROR"
    }

    struct Parameters {
        let fileId: Int64
        let duration: Int32?

        func expirationDate(timestamp: Int32) -> Result<Int32?, Failure> {
            guard let duration, duration != 0 else { return .success(nil) }
            guard let date = Int32(exactly: Int64(timestamp) + Int64(duration)) else { return .failure(.invalidDuration) }
            return .success(date)
        }
    }

    private static func isBooleanNumber(_ number: NSNumber) -> Bool {
        #if canImport(ObjectiveC)
        return type(of: number) == type(of: NSNumber(value: true))
        #else
        return [66, 99].contains(number.objCType.pointee)
        #endif
    }

    static func parse(_ data: [String: Any]?, timestamp: Int32) -> Result<Parameters, Failure> {
        guard let text = data?["custom_emoji_id"] as? String, let fileId = Int64(text), fileId != 0 else {
            return .failure(.invalidEmoji)
        }
        var duration: Int32?
        if let value = data?["duration"] {
            let integer: Int64?
            if let text = value as? String {
                integer = Int64(text)
            } else if let number = value as? NSNumber, !Self.isBooleanNumber(number) {
                integer = Int64(exactly: number.doubleValue)
            } else {
                integer = nil
            }
            guard let integer, integer >= 0, let seconds = Int32(exactly: integer) else { return .failure(.invalidDuration) }
            duration = seconds == 0 ? nil : seconds
        }
        let parameters = Parameters(fileId: fileId, duration: duration)
        return parameters.expirationDate(timestamp: timestamp).map { _ in parameters }
    }

    private enum Phase {
        case loading, prompt, applying, settings, finished
    }

    private final class Request: BrowserPageRequest<Phase> {
        private let context: any AccountContextProtocol
        private let bot: Peer
        private let parameters: Parameters
        private let completion: (Failure?) -> Void
        private let finished: (Request) -> Void

        init(context: any AccountContextProtocol, bot: Peer, parameters: Parameters, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (Failure?) -> Void, finished: @escaping (Request) -> Void) {
            self.parameters = parameters; self.context = context; self.bot = bot; self.completion = completion; self.finished = finished
            super.init(window: window, canPresent: canPresent, phase: .loading, terminalPhase: .finished)
        }

        override func requestDidFinish() { finished(self) }

        private func finish(_ error: Failure?, openPremium: Bool = false) {
            finish { window in
                if openPremium {
                    AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, nil, nil))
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
                let signal = self.context.inlinePacksContext.load(fileId: self.parameters.fileId)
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
            guard let modal = WebbotEmojisetModal(context: context, bot: .init(bot), file: file, completed: { [weak self] result in
                guard let self, self.isCurrent(.prompt) else { return }
                switch result {
                case .success: self.apply(file)
                case .fail: self.finish(.userDeclined)
                }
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
                updateSomeSettingsInteractively(postbox: self.context.account.postbox) { current in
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

    func open(context: any AccountContextProtocol, bot: Peer, parameters: Parameters, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (Failure?) -> Void) {
        BrowserPageRequestSlot.begin(self, at: \.request, canPresent: canPresent) { finished in
            Request(context: context, bot: bot, parameters: parameters, window: window, canPresent: canPresent, completion: completion, finished: finished)
        }?.start()
    }

    func reset() { BrowserPageRequestSlot.remove(&request)?.cancel() }
    deinit { request?.cancel() }
}
