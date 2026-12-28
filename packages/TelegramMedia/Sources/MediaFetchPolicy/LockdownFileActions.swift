import TelegramMediaImages
import TelegramMediaResources
import Foundation
import InputDataUI
import LockdownDialogs
import LockdownMode
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices

private let previewWarningExtensions = ["sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "command", "tool", "terminal", "svg", "html", "htm", "shtml", "xhtml", "xhtm", "mhtml", "webarchive", "app", "exe", "msi", "scr", "bat", "cmd", "com", "bin", "run", "out", "pkg", "mpkg", "dmg", "iso", "img", "sparseimage", "xip", "docm", "xlsm", "pptm", "alias", "lnk", "fileloc", "inetloc", "webloc", "url", "desktop", "plist", "conf", "ini", "md", "scpt", "scptd", "applescript", "workflow", "action", "osax", "jar", "class", "py", "pyc", "pyz", "pyzw", "pyw", "pl", "pm", "rb", "php", "lua", "tcl", "js", "jse", "mjs", "vbs", "vbe", "wsf", "ps1", "psm1", "mobileconfig", "prefpane", "saver", "kext", "plugin", "bundle", "framework", "dylib", "so", "qlgenerator", "mdimporter", "appex", "xpc", "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "lz", "lzma", "cpio", "cpgz", "apk", "ipa", "deb", "rpm", "appimage"]

public func isRiskyFileExtension(_ ext: String) -> Bool {
    return previewWarningExtensions.contains(ext) || PlatformDownloadName.isRiskyForSystem(ext)
}

public func savedName(_ file: TelegramMediaFile?) -> String {
    if let name = file?.fileName, !name.isEmpty { return name }
    return "\(savedFileDate()).\(file.map { fileExt($0.mimeType) ?? "file" } ?? kMediaImageExt)"
}

public func downloadName(_ file: TelegramMediaFile) -> PlatformDownloadName? {
    return PlatformDownloadName(savedName(file), fallbackExtension: fileExt(file.mimeType))
}

func savedFileExtension(_ file: TelegramMediaFile) -> String {
    let name = downloadName(file)?.fileName ?? ""
    return ("_" + name).trimmingCharacters(in: .whitespacesAndNewlines).pathWithSingleSlashes.pathExtension.lowercased()
}

public func needsPreviewWarning(_ file: TelegramMediaFile) -> Bool {
    let fileName = (file.fileName ?? "").lowercased()
    if isRiskyFileExtension(savedFileExtension(file)) || previewWarningExtensions.contains(where: { fileName.hasSuffix("." + $0) }) {
        return true
    }
    guard fileName.pathWithSingleSlashes.pathExtension.isEmpty || LockdownMode.effectiveRule(for: .riskyFiles) != .allow else { return false }
    return fileExt(file.mimeType).map(isRiskyFileExtension) ?? !hasMimeTypes
}

public func canOpenRiskyFileInLockdown(_ file: TelegramMediaFile) -> Bool {
    return ["html", "htm", "xhtml", "shtml", "xhtm"].contains(savedFileExtension(file))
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
          let copy = MediaBoxContent.temporaryCopy(path: path, fileName: name?.fileName ?? fileName)
            ?? name.flatMap({ MediaBoxContent.temporaryCopy(path: path, fileName: $0.neutral.fileName) }) else { return nil }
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
