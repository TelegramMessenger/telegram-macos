import Foundation

public struct ModelViewerRequest {
    public let path: String
    public let fileName: String?
    public let mimeType: String?
    public let fileSize: Int64
    public let canOpenExternally: Bool
    public let showInFinder: (() -> Void)?
    public let saveAs: (() -> Void)?

    public init(path: String, fileName: String?, mimeType: String?, fileSize: Int64, canOpenExternally: Bool, showInFinder: (() -> Void)?, saveAs: (() -> Void)?) {
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.canOpenExternally = canOpenExternally
        self.showInFinder = showInFinder
        self.saveAs = saveAs
    }
}
