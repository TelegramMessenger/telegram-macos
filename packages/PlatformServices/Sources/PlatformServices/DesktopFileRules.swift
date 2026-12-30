import Foundation
import TelegramRust

package typealias DesktopFileFilter = (name: String, extensions: [String], mimeTypes: [String])

package extension PlatformOpenPanelRequest {
    var choosesOnlyFolders: Bool { canChooseDirectories && !canChooseFiles }
}

package enum DesktopFileRules {
    case linux, windows

    package static let media = [
        (type: "public.image", name: "Images", mimeType: "image/*"),
        (type: "public.movie", name: "Videos", mimeType: "video/*"),
        (type: "public.audio", name: "Audio", mimeType: "audio/*"),
    ]

    package static func label(_ text: String?) -> String? {
        text.flatMap { $0.isEmpty || $0.utf8.contains(0) ? nil : $0 }
    }

    package func filter(for request: PlatformOpenPanelRequest) -> DesktopFileFilter? {
        guard !request.choosesOnlyFolders else { return nil }
        if let extensions = request.allowedFileExtensions { return filter(extensions) }
        let types = Set(request.allowedContentTypeIdentifiers ?? []), kinds = Self.media.filter { types.contains($0.type) }
        guard !kinds.isEmpty, kinds.count == types.count else { return nil }
        return (kinds.map(\.name).joined(separator: ", "), kinds.flatMap { mediaFileExtensions(for: $0.type) }, kinds.map(\.mimeType))
    }

    package func filter(_ extensions: [String]?) -> DesktopFileFilter? {
        let extensions = usable(extensions)
        return extensions.isEmpty ? nil : (extensions.map { "*." + $0 }.joined(separator: ", "), extensions, [])
    }

    package func suggestedName(for request: PlatformSavePanelRequest) -> String? {
        guard !request.nameFieldStringValue.isEmpty else { return nil }
        var input = Array(request.nameFieldStringValue.utf8)
        for item in request.allowedFileExtensions ?? [] {
            input.append(0xff)
            input.append(contentsOf: item.utf8)
        }
        let capacity = 255 * 3 + 1
        var output = [UInt8](repeating: 0, count: capacity)
        guard telegram_file_suggested_name(self == .windows ? 1 : 0, input, input.count, &output, capacity) == TELEGRAM_RUST_DONE else { return nil }
        return String(decoding: output.prefix { $0 != 0 }, as: UTF8.self)
    }

    private func usable(_ extensions: [String]?) -> [String] {
        var seen: Set<[UInt8]> = []
        return (extensions ?? []).compactMap { item in
            let item = String(item.unicodeScalars.drop { $0 == "." })
            let isUnsafe = item.unicodeScalars.contains {
                $0 == " " || CharacterSet.controlCharacters.contains($0) || "<>:\"/\\|?*;[]".unicodeScalars.contains($0) || PlatformDownloadName.isBidiControl($0)
            }
            return item.isEmpty || item.hasSuffix(".") || isUnsafe || !seen.insert(folded(item)).inserted ? nil : item
        }
    }

    private func folded(_ text: some StringProtocol) -> [UInt8] {
        self == .windows ? Array(text.lowercased().decomposedStringWithCanonicalMapping.utf8) : text.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
    }
}
