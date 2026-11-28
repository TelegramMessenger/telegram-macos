import AlertsUI
import Cocoa
import LockdownMode
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TGUIKit

private let previewWarningExtensions = ["sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "command", "tool", "terminal", "svg", "html", "htm", "shtml", "xhtml", "xhtm", "mhtml", "webarchive", "app", "exe", "msi", "scr", "bat", "cmd", "com", "bin", "run", "out", "pkg", "mpkg", "dmg", "iso", "img", "sparseimage", "xip", "docm", "xlsm", "pptm", "alias", "lnk", "fileloc", "inetloc", "webloc", "url", "desktop", "plist", "conf", "ini", "md", "scpt", "scptd", "applescript", "workflow", "action", "osax", "jar", "class", "py", "pyc", "pyz", "pyzw", "pyw", "pl", "pm", "rb", "php", "lua", "tcl", "js", "jse", "mjs", "vbs", "vbe", "wsf", "ps1", "psm1", "mobileconfig", "prefpane", "saver", "kext", "plugin", "bundle", "framework", "dylib", "so", "qlgenerator", "mdimporter", "appex", "xpc", "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "zst", "lz", "lzma", "cpio", "cpgz", "apk", "ipa", "deb", "rpm", "appimage"]

public func isRiskyFileExtension(_ ext: String) -> Bool {
    return previewWarningExtensions.contains(ext)
}

public func needsPreviewWarning(_ file: TelegramMediaFile) -> Bool {
    let fileName = (file.fileName ?? "").lowercased()
    if previewWarningExtensions.contains(where: { fileName.hasSuffix("." + $0) }) {
        return true
    }
    guard (fileName.nsstring.pathExtension.isEmpty || LockdownMode.effectiveRule(for: .riskyFiles) != .allow), let ext = fileExt(file.mimeType.lowercased()) else {
        return false
    }
    return isRiskyFileExtension(ext)
}

public func canOpenRiskyFileInLockdown(_ file: TelegramMediaFile) -> Bool {
    let htmlExtensions = ["html", "htm", "xhtml", "shtml", "xhtm"]
    let ext = ((file.fileName ?? "") as NSString).pathExtension.lowercased()
    return htmlExtensions.contains(ext) || (ext.isEmpty && htmlExtensions.contains(fileExt(file.mimeType.lowercased()) ?? ""))
}

public func lockdownFileRule(_ file: TelegramMediaFile, scope: LockdownMode.Scope = .baseline) -> LockdownMode.Rule {
    return needsPreviewWarning(file) ? LockdownMode.effectiveRule(for: .riskyFiles, scope: scope) : .allow
}

public func explainLockdownFileBlock(for window: Window) {
    alert(for: window, info: "Risky files are blocked by your Lockdown Mode settings.") //TODOLANG
}

public func confirmLockdownFileAction(_ file: TelegramMediaFile, for window: Window, scope: LockdownMode.Scope = .baseline, title: String, information: String, action: String, completion: @escaping (Bool) -> Void) {
    guard needsPreviewWarning(file) else {
        completion(true)
        return
    }
    confirmLockdownCategory(for: window, category: .riskyFiles, scope: scope, title: title, information: information, action: action, blockedInformation: "Risky files are blocked by your Lockdown Mode settings.", completion: completion) //TODOLANG
}

public func confirmLockdownFileExport(_ file: TelegramMediaFile, for window: Window, scope: LockdownMode.Scope = .extended, completion: @escaping (Bool) -> Void) {
    let name = file.fileName ?? strings().quickLookPreview
    confirmLockdownFileAction(file, for: window, scope: scope, title: "Export Risky File?", information: "\(name) may contain code or other unsafe content. Export it only if you trust the sender.", action: "Export File", completion: completion) //TODOLANG
}

public func lockdownFileTemporaryCopy(_ file: TelegramMediaFile, path: String, fileName: String) -> String? {
    guard lockdownFileRule(file, scope: .extended) != .never else { return nil }
    return MediaBoxContent.temporaryCopy(path: path, fileName: fileName)
}

func confirmLockdownFileDownload(_ file: TelegramMediaFile, for window: Window, userInitiated: Bool = true, scope: LockdownMode.Scope = .baseline) -> Signal<Bool, NoError> {
    guard lockdownFileRule(file, scope: scope) != .allow else { return .single(true) }
    let name = file.fileName ?? strings().quickLookPreview
    return Signal { subscriber in
        if !userInitiated, lockdownFileRule(file, scope: scope) != .allow {
            subscriber.putNext(false)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let cancelled = Atomic(value: false)
        confirmLockdownFileAction(file, for: window, scope: scope, title: strings().lockdownFileActionsDownloadRiskyFileTitle, information: strings().lockdownFileActionsDownloadRiskyFileInfo(name), action: strings().lockdownFileActionsDownload) { confirmed in
            if !cancelled.with({ $0 }) {
                subscriber.putNext(confirmed && lockdownFileRule(file, scope: scope) != .never)
                subscriber.putCompletion()
            }
        }
        return ActionDisposable { _ = cancelled.swap(true) }
    } |> runOn(.mainQueue())
}
