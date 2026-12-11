import SwiftSignalKit
import LoomCore
import LoomTelegram

public enum AppUpdateLoomLibrary {
    public enum Status: Equatable {
        case checking
        case failed(String)
        case available
        case downloading(current: Int, total: Int)
        case upToDate
        case unarchiving
        case readyToInstall
        case installing
    }

    public struct State: Equatable {
        public let status: Status
        public let version: String
        public let text: String

        public init(status: Status, version: String = "", text: String = "") {
            self.status = status
            self.version = version
            self.text = text
        }
    }

    public static func value(_ state: State) -> Value {
        let status: String
        var error = ""
        var downloadedBytes = 0
        var totalBytes = 0
        switch state.status {
        case .checking: status = "checking"
        case let .failed(text):
            status = "failed"
            error = text
        case .available: status = "available"
        case let .downloading(current, total):
            status = "downloading"
            downloadedBytes = current
            totalBytes = total
        case .upToDate: status = "uptodate"
        case .unarchiving: status = "unarchiving"
        case .readyToInstall: status = "ready"
        case .installing: status = "installing"
        }
        return .record([
            "status": .string(status),
            "error": .string(error),
            "downloadedBytes": .int(downloadedBytes),
            "totalBytes": .int(totalBytes),
            "version": .string(state.version),
            "text": .string(state.text),
        ])
    }

    public static func make(state: Signal<State, NoError>, check: @escaping () -> Void, download: @escaping () -> Void, install: @escaping () -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("appupdate.state") { _, _, update in
            let disposable = (state |> distinctUntilChanged |> deliverOnMainQueue).start(next: { update(value($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAction("appupdate.check") { _, _ in check() }
        libraries.implementAction("appupdate.download") { _, _ in download() }
        libraries.implementAction("appupdate.install") { _, _ in install() }
        return libraries
    }
}
