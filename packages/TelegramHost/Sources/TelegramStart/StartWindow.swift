import Foundation

extension TelegramStart {
    public static func windowArguments(_ arguments: [String], keptIn folder: URL) -> [String] {
        let place = arguments.contains("--size") ? [] : ["--place", folder.appendingPathComponent("window.json").path]
        return place + arguments
    }
}
