import Postbox
import FeatureNavigation
import Cocoa
import TelegramTheme
import PlatformServices

public let photoExts:[String] = ["png","jpg","jpeg","tiff", "heic"]
public let videoExts:[String] = ["mp4","mov","avi", "m4v"]

private final class FilePanelCompletion {
    private var completion: (([String]?) -> Void)?
    init(_ completion: @escaping ([String]?) -> Void) { self.completion = completion }
    func complete(_ result: [String]?) {
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }
    deinit { complete(nil) }
}

private func presentPanel<Result>(_ kind: FilePanelKind, provider: FilePanelPresentationProvider?,
                                  show: @escaping (@escaping (PlatformPanel) -> Void, @escaping (PlatformPanelResult<Result>) -> Void) -> Void,
                                  completion: @escaping (PlatformPanelResult<Result>) -> Void) {
    let presentation = (provider ?? FilePanelsHooks.beginPresentation)?(kind)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
        var shown: PlatformPanel?
        show({ panel in
            shown = panel
            presentation?.show(panel)
        }, { response in
            defer { presentation?.end() }
            if let shown { presentation?.hide(shown) }
            completion(response)
        })
    }
}

public func filePanel(with exts: [String]? = nil, allowMultiple: Bool = true, canChooseDirectories: Bool = false, for window: NSWindow,
                      appearance: NSAppearance? = theme.appearance, presentation: FilePanelPresentationProvider? = nil,
                      cancelled: (() -> Void)? = nil, completion: @escaping ([String]?) -> Void) {
    let completion = FilePanelCompletion(completion)
    presentPanel(.filePicker, provider: presentation, show: { show, finish in
        let request = PlatformOpenPanelRequest(canChooseFiles: true, canChooseDirectories: canChooseDirectories, canCreateDirectories: true,
                                               allowsMultipleSelection: allowMultiple, allowedFileExtensions: exts, appearanceName: appearance?.name.rawValue)
        Platform.current.filePanels.open(request, host: .sheet(window: window), willPresent: show, completion: finish)
    }) { response in
        if case .cancelled = response { cancelled?() }
        completion.complete(response.value?.map(\.path).filter { path in
            guard let exts, !exts.contains((path as NSString).pathExtension.lowercased()) else { return true }
            var directory: ObjCBool = false
            return canChooseDirectories && FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
        })
    }
}

public func selectFolder(for window: NSWindow, presentation: FilePanelPresentationProvider? = nil, completion: @escaping (String) -> Void) {
    presentPanel(.folderPicker, provider: presentation, show: { show, finish in
        let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, canCreateDirectories: true, allowsMultipleSelection: false)
        Platform.current.filePanels.open(request, host: .sheet(window: window), willPresent: show, completion: finish)
    }) { response in
        if let path = response.value?.first?.path { completion(path) }
    }
}

private func copyFile(_ file: String, to path: String, replacing: Bool, completion: @escaping (String) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        if replacing { try? FileManager.default.removeItem(atPath: path) }
        try? MediaBoxContent.copyItem(atPath: file, toPath: path)
        DispatchQueue.main.async { completion(path) }
    }
}

public func savePanel(file: String, ext: String, for window: NSWindow, defaultName: String? = nil,
                      presentation: FilePanelPresentationProvider? = nil, completion: ((String?) -> Void)? = nil) {
    var level: NSWindow.Level?
    presentPanel(.fileSave, provider: presentation, show: { show, finish in
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let request = PlatformSavePanelRequest(nameFieldStringValue: defaultName ?? "\(formatter.string(from: Date())).\(ext)")
        level = window.level
        window.level = .normal
        Platform.current.filePanels.save(request, host: .floating, willPresent: show, completion: finish)
    }) { response in
        defer { if let level { window.level = level } }
        guard let path = response.value?.path else {
            completion?(nil)
            return
        }
        copyFile(file, to: path, replacing: true) { saved in
            completion?(saved)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { FeatureFilePanelsHooks.showSavedPathSuccess(saved) }
        }
    }
}

public func savePanel(file: String, named: String, for window: NSWindow, completion: ((String) -> Void)? = nil) {
    presentPanel(.fileSave, provider: nil, show: { show, finish in
        Platform.current.filePanels.save(PlatformSavePanelRequest(nameFieldStringValue: named), host: .sheet(window: window), willPresent: show, completion: finish)
    }) { response in
        if let path = response.value?.path { copyFile(file, to: path, replacing: false) { completion?($0) } }
    }
}
