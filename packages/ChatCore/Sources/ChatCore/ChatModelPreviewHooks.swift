import Cocoa
import LoomAppKit
import LoomUI
import TelegramCore

public protocol ChatModelPreviewView: AnyObject {
    var slot: LoomViewSlot { get }
    func open(_ request: ChatModelPreviewOpenRequest)
    var openHandler: (() -> Void)? { get set }
    var fetchHandler: (() -> Void)? { get set }
    var fallbackHandler: (() -> Void)? { get set }
    func update(path: String?, fileName: String?, mimeType: String?, backgroundColor: NSColor, foregroundColor: NSColor, isDark: Bool)
}

public struct ChatModelPreviewOpenRequest {
    public let window: Window
    public let path: String
    public let fileName: String?
    public let mimeType: String
    public let fileSize: Int64
    public let canOpenExternally: Bool
    public let showInFinder: (() -> Void)?
    public let saveAs: (() -> Void)?

    public init(window: Window, path: String, fileName: String?, mimeType: String, fileSize: Int64, canOpenExternally: Bool, showInFinder: (() -> Void)?, saveAs: (() -> Void)?) {
        self.window = window
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSize = fileSize
        self.canOpenExternally = canOpenExternally
        self.showInFinder = showInFinder
        self.saveAs = saveAs
    }
}

public struct ChatModelPreviewHooks {
    public let canPreview: (_ fileName: String?, _ mimeType: String, _ fileSize: Int64?) -> Bool
    public let makeView: () -> ChatModelPreviewView

    public init(canPreview: @escaping (_ fileName: String?, _ mimeType: String, _ fileSize: Int64?) -> Bool,
                makeView: @escaping () -> ChatModelPreviewView) {
        self.canPreview = canPreview
        self.makeView = makeView
    }

    public private(set) static var shared: ChatModelPreviewHooks?

    public static func install(_ hooks: ChatModelPreviewHooks) {
        assert(Thread.isMainThread, "ChatModelPreviewHooks.install must be called on the main thread")
        shared = hooks
    }

    public static func canPreview(_ file: TelegramMediaFile) -> Bool {
        guard let shared = shared else {
            return false
        }
        return shared.canPreview(file.fileName, file.mimeType, file.size)
    }
}
