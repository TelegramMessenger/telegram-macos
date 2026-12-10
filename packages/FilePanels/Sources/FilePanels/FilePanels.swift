import Cocoa
import TelegramTheme

public let mediaExts:[String] = ["png","jpg","jpeg","tiff", "heic","mp4","mov","avi", "gif", "m4v"]
public let photoExts:[String] = ["png","jpg","jpeg","tiff", "heic"]
public let videoExts:[String] = ["mp4","mov","avi", "m4v"]
public let audioExts:[String] = ["mp3","wav", "m4a", "ogg"]

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, completion:@escaping ([String]?)->Void) {
    filePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, presentation: FilePanelPresentationProvider?, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, cancelled: nil, completion: completion)
}

public func filePanel(with exts:[String]? = nil, allowMultiple:Bool = true, canChooseDirectories: Bool = false, for window:NSWindow, appearance: NSAppearance? = theme.appearance, presentation: FilePanelPresentationProvider?, cancelled: @escaping () -> Void, completion:@escaping ([String]?)->Void) {
    presentFilePanel(with: exts, allowMultiple: allowMultiple, canChooseDirectories: canChooseDirectories, for: window, appearance: appearance, presentation: presentation, cancelled: cancelled, completion: completion)
}

private func presentFilePanel(with exts: [String]?, allowMultiple: Bool, canChooseDirectories: Bool, for window: NSWindow, appearance: NSAppearance?, presentation: FilePanelPresentationProvider?, cancelled: (() -> Void)?, completion: @escaping ([String]?) -> Void) {
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.filePicker)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = canChooseDirectories
        panel.appearance = appearance
        panel.canCreateDirectories = true
        panel.allowedFileTypes = exts
        panel.allowsMultipleSelection = allowMultiple
        presentation?.show(panel)
        panel.beginSheetModal(for: window) { (response) in
            defer { presentation?.end() }
            presentation?.hide(panel)
            if response == .OK {
                for url in panel.urls {
                    let path:String = url.path
                    if let exts = exts {
                        let ext = (path as NSString).pathExtension.lowercased()
                        var isDirectory: ObjCBool = false
                        if !exts.contains(ext), canChooseDirectories {
                            _ = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                        }
                        if exts.contains(ext) || isDirectory.boolValue {
                            result.append(path)
                        }
                    } else {
                        result.append(path)
                    }
                }
                completion(result)
            } else {
                if response == .cancel { cancelled?() }
                completion(nil)
            }
        }
    })
}

public func selectFolder(for window:NSWindow, completion:@escaping (String)->Void) {
    selectFolder(for: window, presentation: nil, completion: completion)
}

public func selectFolder(for window:NSWindow, presentation: FilePanelPresentationProvider?, completion:@escaping (String)->Void) {
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.folderPicker)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        var result:[String] = []
        let panel:NSOpenPanel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        presentation?.show(panel)
        panel.beginSheetModal(for: window) { (response) in
            defer { presentation?.end() }
            presentation?.hide(panel)
            if response == .OK {
                for url in panel.urls {
                    let path:String = url.path
                    result.append(path)
                }
                if let first = result.first {
                    completion(first)
                }
            }
        }
    })
}

public func savePanel(file:String, ext:String, for window:NSWindow, defaultName: String? = nil, completion:((String?)->Void)? = nil) {
    savePanel(file: file, ext: ext, for: window, defaultName: defaultName, presentation: nil, completion: completion)
}

public func savePanel(file:String, ext:String, for window:NSWindow, defaultName: String? = nil, presentation: FilePanelPresentationProvider?, completion:((String?)->Void)? = nil) {
    
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.fileSave)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        savePanel.nameFieldStringValue = defaultName ?? "\(dateFormatter.string(from: Date())).\(ext)"
        
        let wLevel = window.level
       // if wLevel == .screenSaver {
            window.level = .normal
        //}
        
        presentation?.show(savePanel)
        savePanel.begin { (result) in
            defer { presentation?.end() }
            presentation?.hide(savePanel)
            if result == NSApplication.ModalResponse.OK, let saveUrl = savePanel.url {
                DispatchQueue.global(qos: .userInitiated).async {
                    try? FileManager.default.removeItem(atPath: saveUrl.path)
                    try? FilePanelsHooks.copyItem(atPath: file, toPath: saveUrl.path)
                    DispatchQueue.main.async {
                        completion?(saveUrl.path)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: {
                            FilePanelsHooks.shared?.showSavedPathSuccess(saveUrl.path)
                        })
                    }
                }
            } else {
                completion?(nil)
            }
            window.level = wLevel
        }
        
    })
}

public func savePanel(file:String, named:String, for window:NSWindow, completion:((String)->Void)? = nil) {
    savePanel(file: file, named: named, for: window, presentation: nil, completion: completion)
}

public func savePanel(file:String, named:String, for window:NSWindow, presentation: FilePanelPresentationProvider?, completion:((String)->Void)? = nil) {
    
    let presentation = (presentation ?? FilePanelsHooks.shared?.beginPresentation)?(.fileSave)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: {
        let savePanel:NSSavePanel = NSSavePanel()
        _ = DateFormatter()

        savePanel.nameFieldStringValue = named
        presentation?.show(savePanel)
        savePanel.beginSheetModal(for: window, completionHandler: {(result) in
            defer { presentation?.end() }
            presentation?.hide(savePanel)
            
            if result == NSApplication.ModalResponse.OK, let saveUrl = savePanel.url {
                DispatchQueue.global(qos: .userInitiated).async {
                    try? FilePanelsHooks.copyItem(atPath: file, toPath: saveUrl.path)
                    DispatchQueue.main.async {
                        completion?(saveUrl.path)
                    }
                }
            }
        })
    })
    
}
