import Foundation
import InputView
import RichTextPasteCore

public struct RichTextPaste {
    public typealias Run = PastedTextRun

    public let state: Updated_ChatTextInputState
    public let attachments: [PastedTextAttachment]

    public init(text: String) {
        self.init(runs: [Run(text: text)])
    }

    public init(runs: [Run]) {
        let pasted = PastedText(runs: runs)
        state = Updated_ChatTextInputState(string: pasted.text, attributes: pasted.styles.map(\.attribute))
        attachments = pasted.attachments
    }
}

extension PastedText.Style {
    fileprivate var attribute: ChatTextInputAttribute {
        switch self {
        case let .bold(range): return .bold(range)
        case let .italic(range): return .italic(range)
        case let .code(range): return .code(range)
        case let .strikethrough(range): return .strikethrough(range)
        case let .underline(range): return .underline(range)
        case let .url(range, url): return .url(range, url)
        }
    }
}

extension PastedTextAttachment {
    public var fileWrapper: FileWrapper? {
        let wrapper = FileWrapper(regularFileWithContents: data)
        wrapper.filename = filename
        wrapper.preferredFilename = filename
        return wrapper
    }
}
