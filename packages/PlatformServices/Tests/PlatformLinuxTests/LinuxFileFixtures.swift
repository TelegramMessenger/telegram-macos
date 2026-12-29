import Foundation

func writeFixture(_ text: String, to path: String, in root: URL, options: Data.WritingOptions = []) throws {
    let file = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file, options: options)
}

func installSettingsFixture(_ value: String, in root: URL) throws {
    try writeFixture("#!/bin/sh\necho \"$@\" > '\(root.path)/asked'\ncat '\(root.path)/value'\n", to: "bin/gsettings", in: root)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path + "/bin/gsettings")
    try writeFixture(value + "\n", to: "value", in: root)
    try writeFixture("", to: ".config/dconf/user", in: root)
}
