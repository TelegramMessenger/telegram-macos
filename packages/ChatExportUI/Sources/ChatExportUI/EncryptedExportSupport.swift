import Localization
import Cocoa
import TGUIKit
import SwiftSignalKit
import InputDataUI
import BasicAlerts
import TelegramTheme
import ApiCredentials
import ExportArchive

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
    case failed(String)
}

private func byteCountText(_ value: Int64) -> String {
    return ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
}

func encryptedExportErrorText(_ error: ExportArchiveError) -> String {
    switch error {
    case let .insufficientSpace(required, available):
        return L.encryptedExport.insufficientSpace(byteCountText(required), byteCountText(available))
    case .lowDiskSpace:
        return L.encryptedExport.lowDiskSpace
    case .cancelled:
        return L.encryptedExport.cancelled
    default:
        if error.isDiskFull {
            return L.encryptedExport.diskFull
        }
        if error.isPermissionDenied {
            return L.encryptedExport.folderPermissionDenied
        }
        if case .notADirectory = error {
            return L.encryptedExport.folderUnavailable
        }
        if case let .io(_, _, code) = error, code == ENOENT {
            return L.encryptedExport.folderUnavailable
        }
        return L.encryptedExport.creationFailed
    }
}

func encryptedExportStagingErrorText(_ error: ExportArchiveError) -> String {
    if error.isDiskFull {
        return L.encryptedExport.preparationDiskFull
    }
    if case .io(operation: "mkdir", _, _) = error {
        return L.encryptedExport.privateFolderFailed
    }
    return L.encryptedExport.readFailed
}

func encryptedExportMissingPasswordText() -> String {
    return L.encryptedExport.passwordCreationFailed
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
        return .failed(encryptedExportStagingErrorText(error))
    case let .failed(error):
        return .failed(encryptedExportErrorText(error))
    }
}

func encryptingProgressText(_ fraction: Float) -> String {
    let percent = max(0, min(100, Int(fraction * 100)))
    return L.encryptedExport.encrypting("\(percent)%")
}

final class ExportPasswordBox {
    let password: String
    private let pasteboard: NSPasteboard
    private let copiedState = Atomic<Bool>(value: false)
    private let copiedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let revealedState = Atomic<Bool>(value: false)

    init(password: String, pasteboard: NSPasteboard = .general) {
        self.password = password
        self.pasteboard = pasteboard
    }

    var copied: Bool {
        return copiedState.with { $0 }
    }

    var copiedSignal: Signal<Bool, NoError> {
        return copiedPromise.get()
    }

    var revealed: Bool {
        return revealedState.with { $0 }
    }

    func reveal() {
        _ = revealedState.swap(true)
    }

    func copy() {
        let pasteboard = self.pasteboard
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealed], owner: nil)
        pasteboard.setString(password, forType: .string)
        pasteboard.setString(password, forType: concealed)
        _ = copiedState.swap(true)
        copiedPromise.set(true)
    }

    func copySelection(_ selection: String) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(selection, forType: .string)
    }
}

func copyExportPassword(_ box: ExportPasswordBox, window: Window) {
    box.copy()
    showModalText(for: window, text: L.encryptedExport.passwordCopiedToClipboard)
}

func openInDefaultBrowser(_ url: URL) {
    let workspace = NSWorkspace.shared
    guard let probe = URL(string: "https://telegram.org"), let browser = workspace.urlForApplication(toOpen: probe) else {
        workspace.open(url)
        return
    }
    if #available(macOS 10.15, *) {
        workspace.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    } else {
        _ = try? workspace.open([url], withApplicationAt: browser, options: [], configuration: [:])
    }
}
