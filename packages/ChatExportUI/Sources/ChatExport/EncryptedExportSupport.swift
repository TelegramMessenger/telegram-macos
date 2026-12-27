import Foundation
import SwiftSignalKit
import ExportArchive
import PlatformServices

package func makeExportPassword() -> String? {
    return try? ExportPassword.generate()
}

extension ExportFailure {
    package init(archive error: ExportArchiveError) {
        switch error {
        case let .insufficientSpace(required, available): self.init(.insufficientSpace, required: required, available: available)
        case .lowDiskSpace: self.init(.lowDiskSpace)
        case .cancelled: self.init(.cancelled)
        case .notADirectory, .io(_, _, ENOENT): self.init(.folderUnavailable)
        default: self.init(error.isDiskFull ? .diskFull : (error.isPermissionDenied ? .permissionDenied : .creation))
        }
    }

    package init(staging error: ExportArchiveError) {
        if error.isDiskFull {
            self.init(.stagingDiskFull)
        } else if case .io(operation: "mkdir", _, _) = error {
            self.init(.stagingFolder)
        } else {
            self.init(.stagingRead)
        }
    }
}

package func exportUpdates(on queue: String, encrypted: Bool, password: String?, stagingRoot: URL, destinationPath: String, folderName: @escaping () -> String,
                           run: @escaping (_ outputURL: URL?, _ cancelled: Atomic<Bool>, _ emit: @escaping (ExportUpdate) -> Void) -> Void) -> Signal<ExportUpdate, NoError> {
    return Signal { subscriber in
        let cancelled = Atomic<Bool>(value: false)
        Queue(name: queue).async {
            defer { subscriber.putCompletion() }
            guard encrypted else { return run(nil, cancelled, subscriber.putNext) }
            guard let password, !password.isEmpty else { return subscriber.putNext(.failed(ExportFailure(.password))) }
            var failedChats: [ExportFailedChat]?
            let destination = URL(fileURLWithPath: destinationPath, isDirectory: true)
            let outcome = EncryptedExportJob.run(stagingRoot: stagingRoot, destinationDirectory: destination, folderName: folderName(), password: password, isCancelled: { cancelled.with { $0 } }, produce: { folder in
                run(folder, cancelled) { update in
                    if case let .completed(_, failures, _) = update { failedChats = failures } else { subscriber.putNext(update) }
                }
                return failedChats != nil
            }, progress: { subscriber.putNext(.encrypting(Float($0))) })
            let failure: ExportFailure
            switch outcome {
            case let .exported(url): return subscriber.putNext(.completed(url, failedChats: failedChats ?? [], encrypted: true))
            case let .stagingFailed(error): failure = ExportFailure(staging: error)
            case let .failed(error): failure = ExportFailure(archive: error)
            case .cancelled, .exportFailed: return
            }
            if !cancelled.with({ $0 }) { subscriber.putNext(.failed(failure)) }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    }
}

package final class ExportPasswordBox {
    package let password: String
    private let pasteboard: PlatformPasteboard
    private let copiedState = Atomic<Bool>(value: false)

    package init(password: String, pasteboard: PlatformPasteboard = Platform.current.pasteboard) {
        self.password = password
        self.pasteboard = pasteboard
    }

    package var copied: Bool {
        return copiedState.with { $0 }
    }

    package func copy() {
        let pasteboard = self.pasteboard
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .concealed])
        pasteboard.setString(password, forType: .string)
        pasteboard.setString(password, forType: .concealed)
        _ = copiedState.swap(true)
    }
}

package func openInDefaultBrowser(_ url: URL) {
    let workspace = Platform.current.workspace
    guard let probe = URL(string: "https://telegram.org"), let browser = workspace.urlForApplication(toOpen: probe) else {
        workspace.open(url)
        return
    }
    workspace.open([url], withApplicationAt: browser)
}
