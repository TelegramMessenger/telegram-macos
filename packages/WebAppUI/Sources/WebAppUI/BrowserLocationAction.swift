import Foundation
import InAppSettings
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramCore
import FeatureNavigation
import InputDataUI

final class BrowserLocationAction {
    private enum Phase {
        case permissions, prompt, saving, location, validating, finished
    }

    private final class Request: BrowserPageRequest<Phase> {
        private let context: any AccountContextProtocol
        private let bot: EnginePeer
        private let completion: ([String: Any], UserLocationRequestResult?) -> Void
        private let finished: (Request) -> Void

        init(context: any AccountContextProtocol, bot: EnginePeer, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any], UserLocationRequestResult?) -> Void, finished: @escaping (Request) -> Void) {
            self.context = context; self.bot = bot; self.completion = completion; self.finished = finished
            super.init(window: window, canPresent: canPresent, phase: .permissions, terminalPhase: .finished, recheckAfterPresentation: false)
        }

        override func requestDidFinish() { finished(self) }

        private func finish(_ data: [String: Any], error: UserLocationRequestResult? = nil) {
            guard end() else { return }
            requestDidFinish()
            if !cancelled, canPresent(), window != nil { completion(data, error) }
        }

        func start() {
            startStep(.permissions, signal: {
                webAppPermissionsState(engine: self.context.engine, peerId: self.bot.id) |> take(1) |> deliverOnMainQueue
            }, next: { [weak self] state in
                guard let self else { return }
                if let permission = state?.location, permission.isRequested {
                    if permission.isAllowed { self.locate() } else { self.finish(["available": false]) }
                } else {
                    self.askPermission()
                }
            }, empty: { [weak self] in self?.finish(["available": false]) })
        }

        private func askPermission() {
            guard let window else {
                finish(["available": false])
                return
            }
            phase = .prompt
            let title = bot.displayTitle
            let information = webAppAlertInformation { L.webApp.locationPermissionText($0.insert(title), $0.insert(title)) }
            LoomAppUI.ask(plain: information, ok: L.webApp.locationPermissionAllow, cancel: L.webApp.locationPermissionDecline, for: window) { [weak self] answer in
                self?.savePermission(answer.ok)
            }
        }

        private func savePermission(_ allowed: Bool) {
            guard isCurrent(.prompt) else { return }
            startStep(.saving, signal: {
                updateWebAppPermissionsStateInteractively(postbox: self.context.account.postbox, peerId: self.bot.id) { current in
                    WebAppPermissionsState(location: .init(isRequested: true, isAllowed: allowed), emojiStatus: current?.emojiStatus)
                } |> deliverOnMainQueue
            }, completed: { [weak self] in
                guard let self else { return }
                if allowed {
                    if let window = self.window {
                        LoomAppUI.toast(L.webApp.locationPermissionSucceed(self.bot.displayTitle), for: window)
                    }
                    guard self.isCurrent(.saving) else { return }
                    self.locate()
                } else {
                    self.finish(["available": false])
                }
            })
        }

        private func locate() {
            startStep(.location, signal: {
                requestUserLocation() |> take(1) |> deliverOnMainQueue
            }, next: { [weak self] result in
                guard let self else { return }
                if case let .success(location) = result {
                    self.validatePermission(location)
                } else {
                    self.finish(["available": false], error: result)
                }
            }, empty: { [weak self] in self?.finish(["available": false]) })
        }

        private func validatePermission(_ location: PlatformLocationFix) {
            startStep(.validating, signal: {
                webAppPermissionsState(engine: self.context.engine, peerId: self.bot.id) |> take(1) |> deliverOnMainQueue
            }, next: { [weak self] state in
                guard let self else { return }
                if let permission = state?.location, permission.isRequested && permission.isAllowed {
                    self.finish(BrowserLocationAction.locationData(location))
                } else {
                    self.finish(["available": false])
                }
            }, empty: { [weak self] in self?.finish(["available": false]) })
        }
    }

    private var request: Request?
    private var checkDisposable = MetaDisposable()
    private var checkId: UUID?

    func reset() {
        let request = BrowserPageRequestSlot.remove(&request)
        checkId = nil
        let checkDisposable = self.checkDisposable
        self.checkDisposable = MetaDisposable()
        request?.cancel()
        checkDisposable.dispose()
    }

    func check(context: any AccountContextProtocol, botId: EnginePeer.Id, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        let id = UUID()
        checkId = id
        let pending = MetaDisposable()
        checkDisposable.set(pending)
        guard checkId == id, canPresent() else { return }
        pending.set((webAppPermissionsState(engine: context.engine, peerId: botId)
        |> then(.single(nil))
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, self.checkId == id, canPresent() else { return }
            self.checkId = nil
            var data: [String: Any] = ["available": true, "access_requested": state?.location?.isRequested ?? false]
            if let permission = state?.location, permission.isRequested {
                data["access_granted"] = permission.isAllowed
            }
            completion(data)
        }))
    }

    func open(context: any AccountContextProtocol, bot: EnginePeer, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any], UserLocationRequestResult?) -> Void) {
        BrowserPageRequestSlot.begin(self, at: \.request, canPresent: canPresent) { finished in
            Request(context: context, bot: bot, window: window, canPresent: canPresent, completion: completion, finished: finished)
        }?.start()
    }

    static func locationData(_ location: PlatformLocationFix) -> [String: Any] {
        let known: (Double?) -> Any = { $0.map { $0 as Any } ?? NSNull() }
        return [
            "available": true,
            "latitude": location.latitude,
            "longitude": location.longitude,
            "altitude": known(location.altitude),
            "course": known(location.course),
            "speed": known(location.speed),
            "horizontal_accuracy": location.accuracy,
            "vertical_accuracy": known(location.altitudeAccuracy),
            "course_accuracy": known(location.courseAccuracy),
            "speed_accuracy": known(location.speedAccuracy)
        ]
    }

    deinit {
        request?.cancel()
        checkDisposable.dispose()
    }
}
