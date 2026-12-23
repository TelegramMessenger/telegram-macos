import DocumentRecords
import Foundation
import PlatformServices

extension DocumentOperation {
    public var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    public init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }
}

extension DocumentRequestKind {
    private static let maximumLabelBytes = 4096

    var head: Data {
        var head = IsolatedWriter()
        switch self {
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
        return head.data
    }

    static func decode(_ operation: DocumentOperation, _ head: Data) -> Self? {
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
