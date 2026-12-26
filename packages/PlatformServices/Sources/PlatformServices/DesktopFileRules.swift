import Foundation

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
    private static let componentLimit = 255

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
        let extensions = usable(request.allowedFileExtensions)
        func complete(_ name: String) -> String? {
            component(name).map { name in extensions.isEmpty || ending(of: name, extensions) != nil ? name : name + "." + extensions[0] }
        }
        return complete(request.nameFieldStringValue).flatMap { name in
            guard units(name) > Self.componentLimit else { return name }
            return shortened(name, extensions).flatMap(complete).flatMap { units($0) > Self.componentLimit ? nil : $0 }
        }
    }

    private func usable(_ extensions: [String]?) -> [String] {
        var seen: Set<[UInt8]> = []
        return (extensions ?? []).compactMap { item in
            let item = String(item.unicodeScalars.drop { $0 == "." })
            let isUnsafe = item.unicodeScalars.contains {
                $0.value < 33 || $0.value == 127 || "<>:\"/\\|?*;[]".unicodeScalars.contains($0) || PlatformDownloadName.isBidiControl($0)
            }
            return item.isEmpty || item.hasSuffix(".") || isUnsafe || !seen.insert(folded(item)).inserted ? nil : item
        }
    }

    private func component(_ name: String) -> String? {
        if self == .windows { return PlatformDownloadName.windowsComponent(name) }
        let name = String(String.UnicodeScalarView(name.unicodeScalars.map {
            $0 == "/" || $0.value == 0 || PlatformDownloadName.isBidiControl($0) ? "_" : $0
        }))
        return ["", ".", ".."].contains(name) ? nil : name
    }

    private func ending(of name: String, _ extensions: [String]) -> String.Index? {
        extensions.compactMap { item in
            let start = name.unicodeScalars.index(name.endIndex, offsetBy: -item.unicodeScalars.count - 1, limitedBy: name.startIndex)
            return start.flatMap { folded(name[$0...]) == folded("." + item) ? $0 : nil }
        }.min()
    }

    private func shortened(_ name: String, _ extensions: [String]) -> String? {
        let suffix = name[(ending(of: name, extensions) ?? name.unicodeScalars.dropFirst().lastIndex(of: ".") ?? name.endIndex)...]
        var room = Self.componentLimit - units(suffix)
        let stem = name[..<suffix.startIndex].prefix {
            room -= units(String($0))
            return room >= 0
        }
        return stem.isEmpty ? nil : String(stem + suffix)
    }

    private func units(_ text: some StringProtocol) -> Int { self == .windows ? text.utf16.count : text.utf8.count }

    private func folded(_ text: some StringProtocol) -> [UInt8] {
        self == .windows ? Array(text.lowercased().utf8) : text.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }
    }
}
