import CLoomHost
import Foundation
import PlatformServices

enum ClientPaste: Equatable {
    case files([URL])
    case picture(Data, name: String)
    case text(String)

    static var receive: (() -> Void)?

    private static let pictures: [(type: PlatformPasteboardType, name: String)] = [
        (.png, "image.png"), (PlatformPasteboardType("public.jpeg"), "image.jpg"), (PlatformPasteboardType("com.compuserve.gif"), "image.gif"), (PlatformPasteboardType("org.webmproject.webp"), "image.webp"),
        (PlatformPasteboardType("public.heic"), "image.heic"), (.tiff, "image.tiff"), (PlatformPasteboardType("com.microsoft.bmp"), "image.bmp"), (.pdf, "document.pdf"),
    ]

    static func media(_ board: PlatformPasteboard) -> ClientPaste? {
        if let paths = board.filePaths, !paths.isEmpty { return .files(paths.map { URL(fileURLWithPath: $0) }) }
        guard let type = board.availableType(from: pictures.map(\.type)), let name = pictures.first(where: { $0.type == type })?.name,
              let data = board.data(forType: type), !data.isEmpty else { return nil }
        return .picture(data, name: name)
    }

    static func text(_ board: PlatformPasteboard) -> ClientPaste? {
        board.string(forType: .string).flatMap { $0.isEmpty ? nil : .text($0) }
    }

    static func listen() {
        guard ClientServices.sharesClipboard else { return }
        loom_host_on_paste { ClientPaste.receive?() }
    }
}
