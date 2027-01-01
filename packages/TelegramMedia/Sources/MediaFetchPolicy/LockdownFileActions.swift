import TelegramMediaImages
import TelegramMediaResources
import Foundation
import InputDataUI
import LockdownDialogs
import LockdownMode
import SwiftSignalKit
import TelegramCore
import TelegramRust
import TelegramTheme
import TelegramUtils
import PlatformServices

func savedFileVerdict(_ file: TelegramMediaFile) -> (flags: UInt8, name: String, panelExt: String) {
    let raw = file.fileName ?? ""
    let date = raw.isEmpty ? savedFileDate() : ""
    var input: [UInt8] = [(hasMimeTypes ? 1 : 0) | (LockdownMode.effectiveRule(for: .riskyFiles) != .allow ? 2 : 0)]
    input.append(counted: raw.utf8)
    input.append(counted: (fileExt(file.mimeType) ?? "").utf8)
    input.append(counted: date.utf8)
    guard let out = telegram_export_text_name(10, input, input.count).bytes else { return (5, date, "file") }
    var reader = TelegramRustReader(out)
    return (reader.u8() ?? 5, reader.string() ?? date, reader.string() ?? "file")
}

public func isRiskyFileExtension(_ ext: String) -> Bool {
    var input: [UInt8] = [14]
    input.append(contentsOf: ext.utf8)
    return telegram_export_text_name(9, input, input.count).bytes?.first == 1
}

public func savedName(_ file: TelegramMediaFile?) -> String {
    file.map { savedFileVerdict($0).name } ?? "\(savedFileDate()).\(kMediaImageExt)"
}

public func downloadName(_ file: TelegramMediaFile) -> PlatformDownloadName? {
    PlatformDownloadName(savedName(file), fallbackExtension: fileExt(file.mimeType))
}

public func needsPreviewWarning(_ file: TelegramMediaFile) -> Bool {
    (savedFileVerdict(file).flags & 1) != 0
}

public func canOpenRiskyFileInLockdown(_ file: TelegramMediaFile) -> Bool {
    (savedFileVerdict(file).flags & 2) != 0
}

public func lockdownFileRule(_ file: TelegramMediaFile, scope: LockdownMode.Scope = .baseline) -> LockdownMode.Rule {
    return needsPreviewWarning(file) ? LockdownMode.effectiveRule(for: .riskyFiles, scope: scope) : .allow
}

public func explainLockdownFileBlock(for window: PlatformWindow) {
    LoomAppUI.info(L.lockdown.blockedRiskyFiles, for: window)
}

public func confirmLockdownFileAction(_ file: TelegramMediaFile, for window: PlatformWindow, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    guard needsPreviewWarning(file) else {
        completion(true)
        return
    }
    confirmLockdownCategory(for: window, category: .riskyFiles, scope: scope, title: title, information: information, action: action, blockedInformation: L.lockdown.blockedRiskyFiles, completion: completion)
}

public func confirmLockdownFileExport(_ file: TelegramMediaFile, for window: PlatformWindow, scope: LockdownMode.Scope = .extended, completion: @escaping (Bool) -> Void) {
    let name = file.fileName ?? L.quickLook.preview
    confirmLockdownFileAction(file, for: window, scope: scope, title: L.lockdown.fileActionsExportRiskyFileTitle, information: L.lockdown.fileActionsExportRiskyFileInfo(name), action: L.lockdown.fileActionsExportFile, completion: completion)
}

public func lockdownFileTemporaryCopy(_ file: TelegramMediaFile, path: String, fileName: String) -> String? {
    let name = PlatformDownloadName(fileName, fallbackExtension: nil)
    guard lockdownFileRule(file, scope: .extended) != .never,
          let copy = EngineMediaBoxContent.temporaryCopy(path: path, fileName: name?.fileName ?? fileName)
            ?? name.flatMap({ EngineMediaBoxContent.temporaryCopy(path: path, fileName: $0.neutral.fileName) }) else { return nil }
    let unannounced = isRiskyFileExtension(copy.pathWithSingleSlashes.pathExtension.lowercased()) && !needsPreviewWarning(file)
    return unannounced && LockdownMode.effectiveRule(for: .riskyFiles, scope: .extended) != .allow ? nil : copy
}

func confirmLockdownFileDownload(_ file: TelegramMediaFile, for window: PlatformWindow, userInitiated: Bool = true, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    guard lockdownFileRule(file, scope: scope) != .allow else { return .single(true) }
    let name = file.fileName ?? L.quickLook.preview
    return Signal { subscriber in
        if !userInitiated, lockdownFileRule(file, scope: scope) != .allow {
            subscriber.putNext(false)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let cancelled = Atomic(value: false)
        confirmLockdownFileAction(file, for: window, scope: scope, title: L.lockdown.fileActionsDownloadRiskyFileTitle, information: L.lockdown.fileActionsDownloadRiskyFileInfo(name), action: L.lockdown.fileActionsDownload) { confirmed in
            if !cancelled.with({ $0 }) {
                subscriber.putNext(confirmed && lockdownFileRule(file, scope: scope) != .never)
                subscriber.putCompletion()
            }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    } |> runOn(.mainQueue())
}
