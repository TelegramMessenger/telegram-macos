import Foundation

public enum FilePanelKind {
    case filePicker
    case folderPicker
    case fileSave
    case photoPicker
}

public struct FilePanelPresentation {
    public let show: (AnyObject) -> Void
    public let hide: (AnyObject) -> Void
    public let end: () -> Void

    public init(show: @escaping (AnyObject) -> Void, hide: @escaping (AnyObject) -> Void, end: @escaping () -> Void) {
        self.show = show
        self.hide = hide
        self.end = end
    }
}

public typealias FilePanelPresentationProvider = (FilePanelKind) -> FilePanelPresentation

public struct FilePanelsHooks {
    public let showSavedPathSuccess: (String) -> Void
    public let copyItem: ((String, String) throws -> Void)?
    public let beginPresentation: FilePanelPresentationProvider?

    public init(showSavedPathSuccess: @escaping (String) -> Void, copyItem: ((String, String) throws -> Void)? = nil, beginPresentation: FilePanelPresentationProvider? = nil) {
        self.showSavedPathSuccess = showSavedPathSuccess
        self.copyItem = copyItem
        self.beginPresentation = beginPresentation
    }

    private static var installed: FilePanelsHooks?

    public static var shared: FilePanelsHooks? {
        return installed
    }

    public static func install(_ hooks: FilePanelsHooks) {
        installed = hooks
    }

    public static func copyItem(atPath sourcePath: String, toPath destinationPath: String) throws {
        if let copyItem = installed?.copyItem {
            try copyItem(sourcePath, destinationPath)
        } else {
            try FileManager.default.copyItem(atPath: sourcePath, toPath: destinationPath)
        }
    }
}
