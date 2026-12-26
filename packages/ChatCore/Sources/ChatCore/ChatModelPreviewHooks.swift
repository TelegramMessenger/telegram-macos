import Foundation
import LoomCore; import PlatformServices
import LoomUI
import TelegramContext
import TelegramCore

public protocol ChatModelPreviewView: AnyObject {
    func open(_ request: ChatModelPreviewOpenRequest)
    var openHandler: (() -> Void)? { get set }
    var fetchHandler: (() -> Void)? { get set }
    var fallbackHandler: (() -> Void)? { get set }
    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: PlatformColor, foregroundColor: PlatformColor, isDark: Bool)
}

public struct ChatModelPreviewOpenRequest {
    public let context: any AccountContextProtocol
    public let path: String
    public let fileName: String?
    public let mimeType: String
    public let fileSize: Int64
    public let canOpenExternally: Bool
    public let showInFinder: (() -> Void)?
    public let saveAs: (() -> Void)?

    public init(context: any AccountContextProtocol, path: String, fileName: String?, mimeType: String, fileSize: Int64, canOpenExternally: Bool, showInFinder: (() -> Void)?, saveAs: (() -> Void)?) {
        self.context = context
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.canOpenExternally = canOpenExternally
        self.showInFinder = showInFinder
        self.saveAs = saveAs
    }
}

public enum ChatModelPreviewHooks {
    public static var canPreview: (_ fileName: String?, _ mimeType: String, _ fileSize: Int64?) -> Bool = { _, _, _ in false }

    public static func canPreview(_ file: TelegramMediaFile) -> Bool {
        canPreview(file.fileName, file.mimeType, file.size)
    }
}
