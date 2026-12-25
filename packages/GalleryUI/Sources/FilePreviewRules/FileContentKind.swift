import Foundation

public enum FileContentKind {
    case executable
    case script
    case archive
    case pdf
    case other
}

private func fileContentKind(at path: String) -> FileContentKind {
    guard let handle = FileHandle(forReadingAtPath: path) else {
        return .other
    }
    let head = [UInt8](handle.readData(ofLength: 8))
    handle.closeFile()
    guard head.count >= 4 else {
        return .other
    }
    let magic = UInt32(head[0]) << 24 | UInt32(head[1]) << 16 | UInt32(head[2]) << 8 | UInt32(head[3])
    switch magic {
    case 0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA, 0x7F454C46:
        return .executable
    case 0x504B0304, 0x52617221, 0x377ABCAF, 0x1F8B0800, 0x1F8B0808, 0x425A6839, 0xFD377A58:
        return .archive
    case 0x25504446:
        return .pdf
    default:
        break
    }
    if head[0] == 0x4D, head[1] == 0x5A {
        return .executable
    }
    if head[0] == 0x23, head[1] == 0x21 {
        return .script
    }
    return .other
}

private let archiveFormats: Set<String> = ["docx", "dotx", "xlsx", "xltx", "pptx", "potx", "ppsx", "vsdx", "odt", "ott", "ods", "ots", "odp", "otp", "odg", "odf",
                                           "pages", "numbers", "key", "epub", "cbz", "cbr", "sketch", "kmz", "aar", "nupkg", "tgs", "usdz", "pkpass", "pkpasses",
                                           "xmind", "fig", "xd", "idml", "3mf", "xps", "oxps", "procreate", "kra", "ora"]

private func fileExtension(_ name: String) -> String {
    let component = name.split(separator: "/").last.map(String.init) ?? ""
    return (component as NSString).pathExtension.lowercased()
}

public func fileContentMismatch(path: String, fileName: String?, allowsExtension: (String) -> Bool) -> FileContentKind? {
    let named = fileExtension(fileName ?? "")
    let ext = named.isEmpty ? fileExtension(path) : named
    let kind = fileContentKind(at: path)
    switch kind {
    case .other:
        return nil
    case .pdf:
        return ext == "pdf" || ext == "ai" ? nil : kind
    case .archive:
        return allowsExtension(ext) || archiveFormats.contains(ext) ? nil : kind
    case .executable, .script:
        return allowsExtension(ext) ? nil : kind
    }
}
