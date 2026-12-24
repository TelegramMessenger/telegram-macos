import Foundation
import SwiftSignalKit
import ApiCredentials
import ExportArchive
import PlatformServices

var exportStagingRoot: URL {
    let container = ApiEnvironment.containerURL ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    return container.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
}

public func sweepExportStaging() {
    DispatchQueue.global(qos: .utility).async {
        ExportStagingDirectory.sweep(root: exportStagingRoot)
    }
}

func makeExportPassword() -> String? {
    return try? ExportPassword.generate()
}

enum EncryptedExportResult {
    case exported(URL)
    case cancelled
    case exportFailed
    case failed(ExportFailure)
}

extension ExportFailure {
    init(archive error: ExportArchiveError) {
        switch error {
        case let .insufficientSpace(required, available): self.init(.insufficientSpace, required: required, available: available)
        case .lowDiskSpace: self.init(.lowDiskSpace)
        case .cancelled: self.init(.cancelled)
        case .notADirectory, .io(_, _, ENOENT): self.init(.folderUnavailable)
        default: self.init(error.isDiskFull ? .diskFull : (error.isPermissionDenied ? .permissionDenied : .creation))
        }
    }

    init(staging error: ExportArchiveError) {
        if error.isDiskFull {
            self.init(.stagingDiskFull)
        } else if case .io(operation: "mkdir", _, _) = error {
            self.init(.stagingFolder)
        } else {
            self.init(.stagingRead)
        }
    }
}

func runEncryptedExport(destinationPath: String, folderName: String, password: String, cancelled: Atomic<Bool>, produce: (URL) -> Bool, progress: @escaping (Float) -> Void) -> EncryptedExportResult {
    let outcome = EncryptedExportJob.run(stagingRoot: exportStagingRoot, destinationDirectory: URL(fileURLWithPath: destinationPath, isDirectory: true), folderName: folderName, password: password, isCancelled: {
        return cancelled.with { $0 }
    }, produce: produce, progress: { fraction in
        progress(Float(fraction))
    })
    switch outcome {
    case let .exported(url):
        return .exported(url)
    case .cancelled:
        return .cancelled
    case .exportFailed:
        return .exportFailed
    case let .stagingFailed(error):
        return .failed(ExportFailure(staging: error))
    case let .failed(error):
        return .failed(ExportFailure(archive: error))
    }
}

final class ExportPasswordBox {
    let password: String
    private let pasteboard: PlatformPasteboard
    private let copiedState = Atomic<Bool>(value: false)

    init(password: String, pasteboard: PlatformPasteboard = Platform.current.pasteboard) {
        self.password = password
        self.pasteboard = pasteboard
    }

    var copied: Bool {
        return copiedState.with { $0 }
    }

    func copy() {
        let pasteboard = self.pasteboard
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .concealed])
        pasteboard.setString(password, forType: .string)
        pasteboard.setString(password, forType: .concealed)
        _ = copiedState.swap(true)
    }
}

func openInDefaultBrowser(_ url: URL) {
    let workspace = Platform.current.workspace
    guard let probe = URL(string: "https://telegram.org"), let browser = workspace.urlForApplication(toOpen: probe) else {
        workspace.open(url)
        return
    }
    workspace.open([url], withApplicationAt: browser)
}
