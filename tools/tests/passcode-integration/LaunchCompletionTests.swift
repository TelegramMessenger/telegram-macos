import XCTest
import BuildConfig
import SwiftSignalKit

private struct ThemePaletteSettings: Equatable {
    let identifier: String
}

private struct LocalizationSettings: Equatable {
    let identifier: String
}

private enum LaunchTimeline {
    static func mark(_ name: String) {}
}

private enum SharedDataKeys {
    static let localizationSettings = 0
}

private struct LaunchSharedData {
    func get<T>(_ type: T.Type) -> T? {
        return LocalizationSettings(identifier: "launch localization") as? T
    }
}

private final class LaunchMetadataTransaction {
    var challenge: PostboxAccessChallengeData

    init(challenge: PostboxAccessChallengeData) {
        self.challenge = challenge
    }

    func getAccessChallengeData() -> PostboxAccessChallengeData { challenge }
    func setAccessChallengeData(_ value: PostboxAccessChallengeData) { challenge = value }
    func getSharedData(_ key: Int) -> LaunchSharedData? { LaunchSharedData() }
}

private final class LaunchMetadataAccountManager {
    private let lock = NSLock()
    private let state: LaunchMetadataTransaction

    init(challenge: PostboxAccessChallengeData) {
        self.state = LaunchMetadataTransaction(challenge: challenge)
    }

    var challenge: PostboxAccessChallengeData {
        lock.lock()
        defer { lock.unlock() }
        return state.challenge
    }

    func transaction<T>(_ body: @escaping (LaunchMetadataTransaction) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.lock.lock()
            let value = body(self.state)
            self.lock.unlock()
            subscriber.putNext(value)
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }
}

private func themeSettingsView(accountManager: LaunchMetadataAccountManager) -> Signal<ThemePaletteSettings, NoError> {
    return .single(ThemePaletteSettings(identifier: "launch theme"))
}

func runLaunchMetadataFixture(appEncryption: AppEncryptionParameters, challenge: PostboxAccessChallengeData, completed: @escaping (PostboxAccessChallengeData) -> Void) {
    let accountManager = LaunchMetadataAccountManager(challenge: challenge)
__APP_LAUNCH_METADATA__
        XCTAssertEqual(themeSettings, ThemePaletteSettings(identifier: "launch theme"))
        XCTAssertEqual(localization, LocalizationSettings(identifier: "launch localization"))
        completed(accountManager.challenge)
    })
}
