import Foundation

public struct FilePanelsHooks {
    public let showSavedPathSuccess: (String) -> Void
    public let copyItem: ((String, String) throws -> Void)?

    public init(showSavedPathSuccess: @escaping (String) -> Void, copyItem: ((String, String) throws -> Void)? = nil) {
        self.showSavedPathSuccess = showSavedPathSuccess
        self.copyItem = copyItem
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
