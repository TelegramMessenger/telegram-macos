import DocumentRecords
import Foundation

public enum DocumentImportRequest {
    case text(Data, DocumentTextFormat, DocumentMarkdownLockdown? = nil)
    case contact(Data)

    public static let maximumBytes = DocumentLimits.maximumInputBytes
    private static let magic = Data([68, 79, 67, 73, 77, 80, 81, 1])
    private static let contactKind = 0
    private static let maximumLabelBytes = 4096

    public var isValid: Bool {
        switch self {
        case let .text(data, format, lockdown):
            guard !data.isEmpty, data.count <= format.maximumBytes, lockdown?.isValid != false else { return false }
            return format.isInlineMarkdown ? lockdown == nil || format != .outgoingMarkdown : lockdown == nil && format.sourceFormat != .markdown && format != .preparedMarkdown
        case let .contact(data):
            return !data.isEmpty && data.count <= DocumentLimits.maximumContactBytes
        }
    }

    public func encode() -> Data? {
        guard isValid else { return nil }
        var writer = DocumentWireWriter(magic: Self.magic)
        switch self {
        case let .text(data, format, lockdown):
            writer.integer(Int(format.rawValue))
            writer.bool(lockdown != nil)
            if let lockdown {
                writer.string(lockdown.imageWithAlt)
                writer.string(lockdown.image)
            }
            guard data.count <= Self.maximumBytes - writer.data.count - 4 else { return nil }
            writer.content(data)
        case let .contact(data):
            writer.integer(Self.contactKind)
            writer.content(data)
        }
        return writer.data
    }

    public init?(_ data: Data) {
        guard let decoded = DocumentWireReader.decode(data, magic: Self.magic, limit: Self.maximumBytes, { reader -> Self? in
            let kind = try reader.integer()
            let request: Self
            if kind == Self.contactKind {
                request = .contact(try reader.content(limit: DocumentLimits.maximumContactBytes))
            } else {
                guard let format = Int32(exactly: kind).flatMap(DocumentTextFormat.init(rawValue:)) else { throw DocumentWireError.invalid }
                let lockdown = try reader.bool() ? DocumentMarkdownLockdown(imageWithAlt: try reader.string(limit: Self.maximumLabelBytes), image: try reader.string(limit: Self.maximumLabelBytes)) : nil
                request = .text(try reader.content(limit: format.maximumBytes), format, lockdown)
            }
            return request.isValid ? request : nil
        }) else { return nil }
        self = decoded
    }
}

public enum DocumentImportReply {
    case text(DocumentAttributedText)
    case inlineMarkdown(DocumentInlineMarkdown)
    case contact(DocumentContact)
    case rejected

    private static let rejection = Data([68, 79, 67, 73, 77, 80, 78, 1])

    public func encode() -> Data {
        let data: Data?
        switch self {
        case let .text(value): data = DocumentTextWire.encode(value)
        case let .inlineMarkdown(value): data = DocumentInlineMarkdownWire.encode(value)
        case let .contact(value): data = DocumentContactWire.encode(value)
        case .rejected: data = nil
        }
        return data ?? Self.rejection
    }

    public init?(_ data: Data, answering request: DocumentImportRequest) {
        if data == Self.rejection {
            self = .rejected
            return
        }
        switch request {
        case let .text(_, format, lockdown) where format.isInlineMarkdown:
            guard let value = DocumentInlineMarkdownWire.decode(data), lockdown == nil || value.isLockedDown else { return nil }
            self = .inlineMarkdown(value)
        case let .text(_, format, _):
            guard let value = DocumentTextWire.decode(data), !format.isSanitized || value.isSanitized else { return nil }
            self = .text(value)
        case .contact:
            guard let value = DocumentContactWire.decode(data) else { return nil }
            self = .contact(value)
        }
    }
}

private extension DocumentInlineMarkdown {
    var isLockedDown: Bool {
        !wantsPage && !entities.contains {
            if case .TextUrl = $0.type { return true }
            return false
        }
    }
}
