import BoundedMemory
import DocumentMessages
import DocumentRecords
import Foundation
import IOSurface
import IsolatedBulk
import PlatformServices

public enum DocumentOperation: UInt32, CaseIterable {
    case warmUp = 1, warmUpSubject, receivedPDF, naturalPDF, text, native, recognize, liftSubject

    public var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    public init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }
}

public struct DocumentRequest {
    public enum Kind: Equatable {
        case warmUp(DocumentWarmupParts)
        case receivedPDF
        case naturalPDF(page: Int, includeText: Bool)
        case text(DocumentTextFormat, DocumentMarkdownLockdown?)
        case native(DocumentNativeKind)
        case recognize(DocumentRecognitionMode, reportsProgress: Bool)
        case liftSubject(CGPoint?)
    }

    private static let maximumLabelBytes = 4096
    public let kind: Kind
    public let surface: IOSurface?
    private let count: Int
    private let read: () -> Data?

    public init(_ kind: Kind, data: Data = Data(), surface: IOSurface? = nil) {
        self.kind = kind
        self.surface = surface
        count = data.count
        read = { data }
    }

    public init?(_ message: IsolatedMessage, as id: IsolatedOperationID) {
        guard let operation = DocumentOperation(id), let parts = IsolatedBulkMessage(message), let kind = Self.kind(operation, parts.head) else { return nil }
        self.kind = kind
        surface = parts.surface
        count = parts.count
        read = parts.copyBytes
        guard isValid else { return nil }
    }

    public var operation: DocumentOperation {
        switch kind {
        case let .warmUp(parts): return parts == .subject ? .warmUpSubject : .warmUp
        case .receivedPDF: return .receivedPDF
        case .naturalPDF: return .naturalPDF
        case .text: return .text
        case .native: return .native
        case .recognize: return .recognize
        case .liftSubject: return .liftSubject
        }
    }

    public func copyData() -> Data? { read() }

    public var isValid: Bool {
        let needsSurface: Bool, bytes: ClosedRange<Int>
        switch kind {
        case let .warmUp(parts):
            guard parts.isValid else { return false }
            (needsSurface, bytes) = (false, 0 ... 0)
        case .receivedPDF: (needsSurface, bytes) = (false, 1 ... DocumentLimits.maximumInputBytes)
        case let .naturalPDF(page, _):
            guard (0 ... Int(Int32.max)).contains(page) else { return false }
            (needsSurface, bytes) = (false, 1 ... DocumentLimits.maximumInputBytes)
        case let .text(format, lockdown):
            guard Self.accepts(format, lockdown) else { return false }
            (needsSurface, bytes) = (false, 1 ... DocumentTextPolicy.maximumInputBytes)
        case let .native(kind): (needsSurface, bytes) = (kind == .passport, 1 ... (kind == .contact ? DocumentLimits.maximumContactBytes : DocumentLimits.maximumInputBytes))
        case .recognize: (needsSurface, bytes) = (true, 0 ... 0)
        case let .liftSubject(point):
            guard point.map({ (0 ... 1).contains($0.x) && (0 ... 1).contains($0.y) }) ?? true,
                  surface.map({ DocumentSubjectWire.validInput(width: $0.width, height: $0.height) }) == true else { return false }
            (needsSurface, bytes) = (true, 1 ... DocumentSubjectWire.maximumColorSpaceBytes)
        }
        return bytes.contains(count) && (surface != nil) == needsSurface && surface.map(DocumentLimits.validSurface) != false
    }

    private static func accepts(_ format: DocumentTextFormat, _ lockdown: DocumentMarkdownLockdown?) -> Bool {
        if let lockdown { return (format == .inlineMarkdown || format == .streamingMarkdown) && lockdown.isValid }
        return format.isInlineMarkdown || format == .preparedMarkdown || (format.isSanitized && format != .sanitizedMarkdown)
    }

    public var message: IsolatedMessage? {
        guard isValid, let data = read() else { return nil }
        var head = IsolatedWriter()
        switch kind {
        case let .warmUp(parts): head.put(parts.rawValue)
        case .receivedPDF: break
        case let .naturalPDF(page, includeText):
            head.put(Int32(page))
            head.put(includeText)
        case let .text(format, lockdown):
            head.put(format.rawValue)
            head.put(lockdown) {
                $0.put($1.imageWithAlt)
                $0.put($1.image)
            }
        case let .native(kind): head.put(kind.rawValue)
        case let .recognize(mode, reportsProgress):
            head.put(mode.rawValue)
            head.put(reportsProgress)
        case let .liftSubject(point):
            head.put(point) {
                $0.put(Double($1.x))
                $0.put(Double($1.y))
            }
        }
        let message = IsolatedMessage(head: head.data, bulk: data, surface: surface)
        return message.attachments.isEmpty && data.count > IsolatedMessage.maximumInlineBytes ? nil : message
    }

    private static func kind(_ operation: DocumentOperation, _ head: Data) -> Kind? {
        IsolatedReader.read(head) { reader in
            switch operation {
            case .warmUp, .warmUpSubject:
                let parts = DocumentWarmupParts(rawValue: try reader.integer())
                try reader.check((parts == .subject) == (operation == .warmUpSubject))
                return .warmUp(parts)
            case .receivedPDF: return .receivedPDF
            case .naturalPDF: return .naturalPDF(page: Int(try reader.integer(Int32.self)), includeText: try reader.bool())
            case .text:
                let format = try value(&reader, DocumentTextFormat.init)
                return .text(format, try reader.optional { reader in
                    DocumentMarkdownLockdown(imageWithAlt: try reader.string(maximum: maximumLabelBytes), image: try reader.string(maximum: maximumLabelBytes))
                })
            case .native: return .native(try value(&reader, DocumentNativeKind.init))
            case .recognize: return .recognize(try value(&reader, DocumentRecognitionMode.init), reportsProgress: try reader.bool())
            case .liftSubject: return .liftSubject(try reader.optional { CGPoint(x: try $0.double(), y: try $0.double()) })
            }
        }
    }

    private static func value<T>(_ reader: inout IsolatedReader, _ make: (Int32) -> T?) throws -> T {
        guard let value = make(try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
        return value
    }
}
