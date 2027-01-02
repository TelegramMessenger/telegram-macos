import DocumentRecords
import Foundation
import TelegramRust

@available(macOS 12.0, *)
public enum DocumentMarkdownReader {
    public static func read(_ source: String) -> DocumentMarkdownText? {
        guard !source.isEmpty else { return nil }
        let input = Array(source.utf8)
        guard let raw = telegram_document_text_markdown(0, input, input.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        guard let textBytes = reader.slice(),
              let stringsBytes = reader.slice(),
              let columnsBytes = reader.slice(),
              let componentCount = reader.items(of: 26) else { return nil }
        var paths: [[DocumentMarkdownText.Component]] = [[]]
        paths.reserveCapacity(componentCount + 1)
        let columnsBase = columnsBytes.startIndex
        for index in 0 ..< componentCount {
            guard let parent = reader.count(),
                  let value = reader.count(),
                  let kind = reader.u8() else { return nil }
            let hint = reader.span(in: stringsBytes)
            guard let colStart = reader.count(),
                  let colEnd = reader.count(),
                  colStart <= colEnd,
                  colEnd <= columnsBytes.count,
                  parent < paths.count else { return nil }
            let columns = columnsBytes[columnsBase + colStart ..< columnsBase + colEnd].map(Int.init)
            let component = DocumentMarkdownText.Component(identity: index + 1, kind: Int(kind), value: value, hint: hint, columns: columns)
            var path = [component]
            path.append(contentsOf: paths[parent])
            paths.append(path)
        }
        guard let runCount = reader.items(of: 32) else { return nil }
        var runs: [DocumentMarkdownText.Run] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.count(),
                  let length = reader.count(),
                  let component = reader.count(),
                  let style = reader.word(UInt16.self),
                  component < paths.count else { return nil }
            let link = reader.span(in: stringsBytes)
            let title = reader.span(in: stringsBytes)
            runs.append(.init(location: location, length: length, components: paths[component], inline: UInt(style), link: link, image: nil, alternate: title))
        }
        let markdown = DocumentMarkdownText(text: String(decoding: textBytes, as: UTF8.self), runs: runs)
        return markdown.isSanitized ? markdown : nil
    }
}
