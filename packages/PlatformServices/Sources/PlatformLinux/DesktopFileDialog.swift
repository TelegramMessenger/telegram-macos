import Foundation

struct DesktopFileDialog {
    var folders = LinuxPrograms.folders

    private static let separator = "//\n"

    func show(_ request: PortalFileChooserRequest, completion: @escaping (PortalFileChooserResponse) -> Void) -> (() -> Void)? {
        let multiple = request.options["multiple"] == .flag(true)
        let foldersOnly = request.options["directory"] == .flag(true)
        let programs = multiple && foldersOnly ? ["zenity", "kdialog"] : ["kdialog", "zenity"]
        guard let program = LinuxPrograms.path(of: programs, in: folders).map({ URL(fileURLWithPath: $0) }) else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = program
        let zenity = program.lastPathComponent == "zenity"
        let urls = !zenity && multiple && !foldersOnly
        process.arguments = zenity ? Self.zenity(request) : Self.kdialog(request, urls: urls)
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global(qos: .userInitiated).async {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let code = process.terminationReason == .exit ? UInt32(process.terminationStatus) : 2
            guard code == 0, data.last == 10, let text = String(data: data.dropLast(), encoding: .utf8) else {
                return completion(PortalFileChooserResponse(code: code, uris: []))
            }
            if urls {
                return completion(PortalFileChooserResponse(code: code, uris: text.components(separatedBy: "\n")))
            }
            let paths = zenity && multiple ? text.components(separatedBy: Self.separator) : [text]
            let uris = paths.allSatisfy { $0.hasPrefix("/") } ? paths.map { URL(fileURLWithPath: $0).absoluteString } : []
            completion(PortalFileChooserResponse(code: code, uris: uris))
        }
        return { if process.isRunning { process.terminate() } }
    }

    private static func zenity(_ request: PortalFileChooserRequest) -> [String] {
        var arguments = ["--file-selection"]
        if let place = place(of: request) { arguments.append("--filename=" + place) }
        if request.method == .save { arguments += ["--save", "--confirm-overwrite"] }
        if request.options["directory"] == .flag(true) { arguments.append("--directory") }
        if request.options["multiple"] == .flag(true) { arguments += ["--multiple", "--separator=" + separator] }
        return arguments + filters(of: request) { "--file-filter=\($0) | \($1)" }
    }

    private static func kdialog(_ request: PortalFileChooserRequest, urls: Bool) -> [String] {
        let place = place(of: request) ?? NSHomeDirectory()
        if request.options["directory"] == .flag(true) { return ["--getexistingdirectory", place] }
        let filter = filters(of: request) { _, globs in globs }
        if request.method == .save { return ["--getsavefilename", URL(fileURLWithPath: place).absoluteString] + filter }
        if urls { return ["--getopenurl", place] + filter + ["--multiple", "--separate-output"] }
        return ["--getopenfilename", place] + filter
    }

    private static func filters(of request: PortalFileChooserRequest, _ argument: (String, String) -> String) -> [String] {
        guard case let .filters(filters)? = request.options["filters"] else { return [] }
        return filters.compactMap { filter in
            let globs = filter.rules.flatMap(PortalFileChooserRequest.globs)
            return globs.isEmpty ? nil : argument(filter.name, globs.joined(separator: " "))
        }
    }

    private static func place(of request: PortalFileChooserRequest) -> String? {
        var folder: String?, name: String?
        if case let .path(bytes)? = request.options["current_folder"] { folder = String(decoding: bytes.dropLast(), as: UTF8.self) }
        if case let .string(text)? = request.options["current_name"] { name = text }
        return folder == nil && name == nil ? nil : (folder ?? NSHomeDirectory()) + "/" + (name ?? "")
    }
}
