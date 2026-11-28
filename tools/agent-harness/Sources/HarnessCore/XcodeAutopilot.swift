import Foundation

enum XcodeAutopilot {
    static let openTool = "XcodeOpenWorkspace"

    static func handles(_ server: MacMCPServer) -> Bool {
        return server.id == "xcode" || (server.command == "xcrun" && server.args.first == "mcpbridge")
    }

    static func needsApproval(_ text: String) -> Bool {
        return text.contains("isn't approved to use Xcode")
    }

    static func stillResolving(_ text: String) -> Bool {
        return text.contains("timed out waiting for hasResolvedInitialRunDestination")
    }

    static let notOpen = "Xcode needs a project open before the agent can use it. Open the project in Xcode (or tell me its path) and ask again; Xcode will ask once to allow the agent."

    static func openWorkspacePath() -> String? {
        let script = """
        if application id "com.apple.dt.Xcode" is running then
            tell application id "com.apple.dt.Xcode"
                try
                    return path of active workspace document
                end try
                try
                    return path of first workspace document
                end try
            end tell
        end if
        return ""
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        guard (try? process.run()) != nil else {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }
}
