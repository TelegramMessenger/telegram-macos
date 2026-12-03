import AssistantStudio
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())

func output(_ text: String, to path: String?) {
    if let path {
        do { try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic) }
        catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    } else {
        print(text, terminator: "")
    }
}

switch arguments.first {
case "guide":
    output(StudioGuide.markdown, to: arguments.dropFirst().first)
case "harness":
    output(StudioGuide.harnessSource, to: arguments.dropFirst().first)
case "catalog":
    output(StudioGuide.catalogJSON, to: arguments.dropFirst().first)
default:
    FileHandle.standardError.write(Data("""
    assistant-guide guide [file.md]      the capability guide the assistant reads
    assistant-guide harness [file.swift] the same guide as tools/agent-harness/Sources/HarnessCore/GuestAddons.generated.swift
    assistant-guide catalog [file.json]  the addon_* entries for telegram-tools.json

    """.utf8))
    exit(2)
}
