import Foundation
import ImageDecodeXPC
import InputDataUI
import LockdownMode
import LoomCore
import PlatformServices
import SwiftSignalKit

public enum LockdownDialogsLoomScreens {
    public static let sliderHooks: (dissolve: (LoomCall, String) -> Void, slide: (LoomCall, Double, Double, String) -> Void, interacting: (LoomCall, Bool) -> Void) = (
        { call, event in (call.host() as LockdownConfirmationSession?)?.dissolve { call.send(event, []) } },
        { call, target, duration, event in (call.host() as LockdownConfirmationSession?)?.slider.slide(to: CGFloat(target), duration: duration) { if !event.isEmpty { call.send(event, []) } } },
        { call, active in (call.host() as LockdownConfirmationSession?)?.slider.setInteracting(active) }
    )

    public typealias State = (enabled: Bool, categories: [(id: String, supported: [String], rule: String, defaultRule: String)])
    public typealias Settings = (state: Signal<State, NoError>, enable: () -> Void, disable: (LoomCall, String, String, String) -> Void, setRule: (String, String) -> Void)

    public static func settings(window: @escaping (LoomCall) -> PlatformWindow?) -> Settings {
        restrictImageFormats()
        return (state, {
            LockdownMode.isEnabled = true
            restrictImageFormats()
        }, { call, title, text, ok in
            if let window = window(call) { disableLockdownMode(for: window, title: title, information: text, action: ok) }
        }, { id, ruleName in
            guard let category = LockdownMode.Category(rawValue: id), let rule = LockdownMode.Rule(rawValue: ruleName) else { return }
            LockdownMode.setRule(rule, for: category)
            restrictImageFormats()
        })
    }

    private static func restrictImageFormats() {
        if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }
    }

    private static var state: Signal<State, NoError> {
        Signal { subscriber in
            func send() {
                subscriber.putNext((LockdownMode.isEnabled, LockdownMode.Category.allCases.map { category in
                    (category.rawValue, category.supportedRules.map(\.rawValue), LockdownMode.rule(for: category).rawValue, category.defaultRule.rawValue)
                }))
            }
            send()
            let observer = LockdownMode.observe { _ in send() }
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> runOn(.mainQueue())
    }
}
