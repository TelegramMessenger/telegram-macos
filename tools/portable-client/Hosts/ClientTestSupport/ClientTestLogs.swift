import Foundation
import TelegramCore

public let clientTestLogs: URL = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-logs")
    try? FileManager.default.removeItem(at: folder)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    Logger.setSharedLogger(Logger(rootPath: folder.path, basePath: folder.path))
    Logger.shared.logToConsole = false
    return folder
}()
