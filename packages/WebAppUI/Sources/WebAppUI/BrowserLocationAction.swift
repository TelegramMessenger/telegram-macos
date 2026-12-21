import CoreLocation
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import Postbox
import FeatureNavigation
import InputDataUI
import LoomAppKit

final class BrowserLocationAction {
    private enum Phase {
        case permissions, prompt, saving, location, validating, finished
    }

    private final class Request: BrowserPageRequest<Phase> {
        private let context: any AccountContextProtocol
        private let bot: Peer
        private let completion: ([String: Any], UserLocationRequestResult?) -> Void
        private let finished: (Request) -> Void

        init(context: any AccountContextProtocol, bot: Peer, window: Window, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any], UserLocationRequestResult?) -> Void, finished: @escaping (Request) -> Void) {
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
                webAppPermissionsState(context: self.context, peerId: self.bot.id) |> take(1) |> deliverOnMainQueue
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
                updateWebAppPermissionsStateInteractively(context: self.context, peerId: self.bot.id) { current in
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
                FeatureNavigationHooks.shared.requestUserLocation() |> take(1) |> deliverOnMainQueue
            }, next: { [weak self] result in
                guard let self else { return }
                if case let .success(location) = result {
                    self.validatePermission(location)
                } else {
                    self.finish(["available": false], error: result)
                }
            }, empty: { [weak self] in self?.finish(["available": false]) })
        }

        private func validatePermission(_ location: CLLocation) {
            startStep(.validating, signal: {
                webAppPermissionsState(context: self.context, peerId: self.bot.id) |> take(1) |> deliverOnMainQueue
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

    func check(context: any AccountContextProtocol, botId: PeerId, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any]) -> Void) {
        let id = UUID()
        checkId = id
        let pending = MetaDisposable()
        checkDisposable.set(pending)
        guard checkId == id, canPresent() else { return }
        pending.set((webAppPermissionsState(context: context, peerId: botId)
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

    func open(context: any AccountContextProtocol, bot: Peer, window: Window, canPresent: @escaping () -> Bool, completion: @escaping ([String: Any], UserLocationRequestResult?) -> Void) {
        BrowserPageRequestSlot.begin(self, at: \.request, canPresent: canPresent) { finished in
            Request(context: context, bot: bot, window: window, canPresent: canPresent, completion: completion, finished: finished)
        }?.start()
    }

    static func locationData(_ location: CLLocation) -> [String: Any] {
        guard CLLocationCoordinate2DIsValid(location.coordinate), location.horizontalAccuracy.isFinite, location.horizontalAccuracy >= 0 else {
            return ["available": false]
        }
        let nonnegative: (Double) -> Any = { $0.isFinite && $0 >= 0 ? $0 as Any : NSNull() }
        var data: [String: Any] = [
            "available": true,
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "altitude": location.verticalAccuracy.isFinite && location.verticalAccuracy >= 0 && location.altitude.isFinite ? location.altitude as Any : NSNull(),
            "course": location.course < 360 ? nonnegative(location.course) : NSNull(),
            "speed": nonnegative(location.speed),
            "horizontal_accuracy": nonnegative(location.horizontalAccuracy),
            "vertical_accuracy": nonnegative(location.verticalAccuracy),
            "course_accuracy": NSNull(),
            "speed_accuracy": NSNull()
        ]
        if #available(macOS 10.15.4, *), location.course >= 0 && location.course < 360 {
            data["course_accuracy"] = nonnegative(location.courseAccuracy)
        }
        if #available(macOS 10.15, *), location.speed.isFinite && location.speed >= 0 {
            data["speed_accuracy"] = nonnegative(location.speedAccuracy)
        }
        return data
    }

    deinit {
        request?.cancel()
        checkDisposable.dispose()
    }
}
