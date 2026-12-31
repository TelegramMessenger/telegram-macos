import Foundation

enum LinuxPrograms {
    static let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]

    static func isExecutableFile(_ path: String, in files: FileManager = .default) -> Bool {
        var isDirectory = ObjCBool(false)
        return files.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue && files.isExecutableFile(atPath: path)
    }

    static func path(of names: [String], in folders: [String] = folders) -> String? {
        names.lazy.flatMap { name in folders.lazy.filter { $0.hasPrefix("/") }.map { $0 + "/" + name } }.first { isExecutableFile($0) }
    }
}
