import Foundation
import LoomAppsCore

public struct LoomAppsFailureNotice: Equatable {
    public let app: String
    public let error: String

    public init(app: String, error: String) {
        self.app = app
        self.error = error
    }

    public static func forLaunch<Success>(
        id: String,
        result: Result<Success, LoomAppStoreError>,
        manifestTitle: (String) -> String?
    ) -> LoomAppsFailureNotice? {
        guard case let .failure(error) = result, error.code != "denied" else { return nil }
        return LoomAppsFailureNotice(app: manifestTitle(id) ?? id, error: error.message)
    }

    public static func forDemoInstall(_ error: Error) -> LoomAppsFailureNotice {
        LoomAppsFailureNotice(app: LoomAppsDemo.chatsGlanceID, error: error.localizedDescription)
    }
}
