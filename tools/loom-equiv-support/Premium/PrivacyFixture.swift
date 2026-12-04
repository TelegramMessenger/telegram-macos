import LoomCore
import SwiftSignalKit

private typealias Effect = (String, [Value]) -> Void

struct GlobalSettings {
    var hideReadTime = true
}

struct PrivacySettings {
    var globalSettings = GlobalSettings()
}

enum PrivacyType { case presence }
enum Visibility { case enableEveryone(disableFor: [Int: Bool]) }
enum PremiumSource { case last_seen }

final class FixturePrivacy {
    fileprivate let effect: Effect
    fileprivate var complete: (() -> Void)?

    fileprivate init(_ effect: @escaping Effect) { self.effect = effect }

    func requestAccountPrivacySettings() -> Signal<PrivacySettings, NoError> {
        Signal { subscriber in
            self.complete = {
                subscriber.putNext(PrivacySettings())
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    func updateGlobalPrivacySettings(settings: GlobalSettings) -> Signal<Never, NoError> {
        effect("hideReadTime", [.bool(settings.hideReadTime)])
        return .complete()
    }

    func updateSelectiveAccountPrivacySettings(type: PrivacyType, settings: Visibility) -> Signal<Never, NoError> {
        switch (type, settings) {
        case let (.presence, .enableEveryone(disableFor: exceptions)):
            effect("showLastSeen", [.list(exceptions.keys.sorted().map(Value.int))])
        }
        return .complete()
    }
}

struct FixtureEngine { let privacy: FixturePrivacy }
protocol AccountContextProtocol {
    var engine: FixtureEngine { get }
    var window: FixtureWindow { get }
}
struct FixtureWindow { fileprivate let effect: Effect }
private struct FixtureAccount: AccountContextProtocol {
    let engine: FixtureEngine
    let window: FixtureWindow
}

struct PremiumBoardingController {
    let context: any AccountContextProtocol
    let source: PremiumSource
    let openFeatures: Bool
}

func showModalText(for window: FixtureWindow, text: String) {
    window.effect("notice", [.string(text)])
}

func prem(with controller: PremiumBoardingController, for window: FixtureWindow) {
    window.effect("boarding", [.string(String(describing: controller.source)), .bool(controller.openFeatures)])
}

public func privacyFixture(effect: @escaping (String, [Value]) -> Void) -> (LoomLibraries, () -> Void) {
    let privacy = FixturePrivacy(effect)
    let context = FixtureAccount(engine: FixtureEngine(privacy: privacy), window: FixtureWindow(effect: effect))
    return (PremiumShowStatusLoomLibrary.make(context: context), {
        let complete = privacy.complete
        privacy.complete = nil
        complete?()
    })
}
