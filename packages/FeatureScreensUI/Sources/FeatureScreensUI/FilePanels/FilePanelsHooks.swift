
public enum FilePanelKind { case filePicker, folderPicker, fileSave, photoPicker }

public struct FilePanelPresentation {
    public let show: (AnyObject) -> Void, hide: (AnyObject) -> Void, end: () -> Void
    public init(show: @escaping (AnyObject) -> Void, hide: @escaping (AnyObject) -> Void, end: @escaping () -> Void) {
        (self.show, self.hide, self.end) = (show, hide, end)
    }
}

public typealias FilePanelPresentationProvider = (FilePanelKind) -> FilePanelPresentation

public enum FilePanelsHooks {
    public static var beginPresentation: FilePanelPresentationProvider?
}
