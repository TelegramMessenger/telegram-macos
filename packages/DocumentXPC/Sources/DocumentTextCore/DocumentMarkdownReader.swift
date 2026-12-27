import DocumentRecords
import Foundation
import TelegramRust

@available(macOS 12.0, *)
public enum DocumentMarkdownReader {
    public static func read(_ source: String) -> DocumentMarkdownText? { measured(source).markdown }

    static func measured(_ source: String) -> (markdown: DocumentMarkdownText?, steps: Int) {
        guard !source.isEmpty else { return (nil, 0) }
        let input = Array(source.utf8)
        guard var raw = telegram_document_text_markdown(0, input, input.count).bytes else { return (nil, 0) }
        var reader = DocumentTextBytes(bytes: raw)
        guard var tag = reader.u8(), var steps = reader.u64().flatMap(Int.init(exactly:)) else { return (nil, 0) }
        if tag == 1 {
            guard let count = reader.u32() else { return (nil, steps) }
            var second: [UInt8] = []
            DocumentTextBytes.appendU32(count, to: &second)
            for _ in 0 ..< count {
                guard let key = reader.slice() else { return (nil, steps) }
                DocumentTextBytes.appendSlice(key, to: &second)
                let text = String(decoding: key, as: UTF8.self)
                if let url = URL(string: text)?.absoluteString {
                    second.append(DocumentTextPolicy.safeLink(url) != nil ? 2 : 1)
                    let utf8 = Array(url.utf8)
                    DocumentTextBytes.appendSlice(utf8[...], to: &second)
                } else {
                    second.append(0)
                }
            }
            second.append(contentsOf: input)
            guard let retried = telegram_document_text_markdown(1, second, second.count).bytes else { return (nil, steps) }
            raw = retried
            reader = DocumentTextBytes(bytes: raw)
            guard let nextTag = reader.u8(), let nextSteps = reader.u64().flatMap(Int.init(exactly:)) else { return (nil, steps) }
            (tag, steps) = (nextTag, nextSteps)
        }
        guard tag == 0,
              let textBytes = reader.slice(),
              let stringsBytes = reader.slice(),
              let columnsBytes = reader.slice(),
              let componentCount = reader.u32() else { return (nil, steps) }
        var paths: [[DocumentMarkdownText.Component]] = [[]]
        paths.reserveCapacity(componentCount + 1)
        let columnsBase = columnsBytes.startIndex
        for index in 0 ..< componentCount {
            guard let parent = reader.u32(),
                  let value = reader.u32(),
                  let kind = reader.u8() else { return (nil, steps) }
            let hint = reader.span(in: stringsBytes)
            guard let colStart = reader.u32(),
                  let colEnd = reader.u32(),
                  colStart <= colEnd,
                  colEnd <= columnsBytes.count,
                  parent < paths.count else { return (nil, steps) }
            let columns = columnsBytes[columnsBase + colStart ..< columnsBase + colEnd].map(Int.init)
            let component = DocumentMarkdownText.Component(identity: index + 1, kind: Int(kind), value: value, hint: hint, columns: columns)
            var path = [component]
            path.append(contentsOf: paths[parent])
            paths.append(path)
        }
        guard let runCount = reader.u32() else { return (nil, steps) }
        var runs: [DocumentMarkdownText.Run] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.u32(),
                  let length = reader.u32(),
                  let component = reader.u32(),
                  let style = reader.u16(),
                  component < paths.count else { return (nil, steps) }
            let link = reader.span(in: stringsBytes)
            let title = reader.span(in: stringsBytes)
            runs.append(.init(location: location, length: length, components: paths[component], inline: UInt(style), link: link, image: nil, alternate: title))
        }
        let markdown = DocumentMarkdownText(text: String(decoding: textBytes, as: UTF8.self), runs: runs)
        return (markdown.isSanitized ? markdown : nil, steps)
    }
}
