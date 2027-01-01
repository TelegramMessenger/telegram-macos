import DocumentRecords
import Foundation
import TelegramRust

public enum MarkdownFormulaMode {
    case inline
    case block
}

public struct MarkdownFormulaDescriptor {
    public let placeholder: String
    public let latex: String
    public let mode: MarkdownFormulaMode
}

public struct MarkdownPreparedSource {
    public let text: String
    public let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
}

public func markdownPreparedSource(data: Data) -> MarkdownPreparedSource? {
    guard data.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
    let bytes = [UInt8](data)
    guard let raw = telegram_document_text_prepare(0, bytes, bytes.count).bytes else { return nil }
    var reader = TelegramRustReader(raw)
    guard let textBytes = reader.slice(), let count = reader.items(of: 5) else { return nil }
    var formulas: [String: MarkdownFormulaDescriptor] = [:]
    formulas.reserveCapacity(count)
    for index in 0 ..< count {
        guard let isBlock = reader.u8(), let latexBytes = reader.slice() else { return nil }
        let placeholder = "TGMDMATH\(index)TGMD"
        formulas[placeholder] = MarkdownFormulaDescriptor(
            placeholder: placeholder,
            latex: String(decoding: latexBytes, as: UTF8.self),
            mode: isBlock != 0 ? .block : .inline
        )
    }
    return MarkdownPreparedSource(text: String(decoding: textBytes, as: UTF8.self), formulasByPlaceholder: formulas)
}
