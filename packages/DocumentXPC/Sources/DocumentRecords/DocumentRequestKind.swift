import Foundation

public enum DocumentNativeKind: Int32 {
    case contact = 1, phone = 3, favicon, wallpaper, sizedImage
    case preparedSVG = 8, boundedImage
}

public struct DocumentWarmupParts: OptionSet {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let pdf = DocumentWarmupParts(rawValue: 1)
    public static let text = DocumentWarmupParts(rawValue: 2)
    public static let vision = DocumentWarmupParts(rawValue: 4)
    public static let contact = DocumentWarmupParts(rawValue: 8)
    public static let subject = DocumentWarmupParts(rawValue: 16)
    public static let all: DocumentWarmupParts = [.pdf, .text, .vision, .contact, .subject]

    var isValid: Bool { Self.all.isSuperset(of: self) && (self == .subject || !contains(.subject)) }
}

public enum DocumentOperation: UInt32, CaseIterable {
    case warmUp = 1, warmUpSubject, receivedPDF, naturalPDF, text, native, recognize, liftSubject
}

public enum DocumentRequestKind: Equatable {
    case warmUp(DocumentWarmupParts)
    case receivedPDF
    case naturalPDF(page: Int, includeText: Bool)
    case text(DocumentTextFormat, DocumentMarkdownLockdown?)
    case native(DocumentNativeKind)
    case recognize(DocumentRecognitionMode, reportsProgress: Bool)
    case liftSubject(CGPoint?)

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.warmUp(a), .warmUp(b)): return a == b
        case (.receivedPDF, .receivedPDF): return true
        case let (.naturalPDF(a, b), .naturalPDF(c, d)): return a == c && b == d
        case let (.text(a, b), .text(c, d)): return a == c && b == d
        case let (.native(a), .native(b)): return a == b
        case let (.recognize(a, b), .recognize(c, d)): return a == c && b == d
        case let (.liftSubject(a), .liftSubject(b)): return a?.x == b?.x && a?.y == b?.y
        default: return false
        }
    }

    public var operation: DocumentOperation {
        switch self {
        case let .warmUp(parts): return parts == .subject ? .warmUpSubject : .warmUp
        case .receivedPDF: return .receivedPDF
        case .naturalPDF: return .naturalPDF
        case .text: return .text
        case .native: return .native
        case .recognize: return .recognize
        case .liftSubject: return .liftSubject
        }
    }

    public func accepts(bytes count: Int, image: (width: Int, height: Int)? = nil) -> Bool {
        let needsImage: Bool, bytes: ClosedRange<Int>
        switch self {
        case let .warmUp(parts):
            guard parts.isValid else { return false }
            (needsImage, bytes) = (false, 0 ... 0)
        case .receivedPDF: (needsImage, bytes) = (false, 1 ... DocumentLimits.maximumInputBytes)
        case let .naturalPDF(page, _):
            guard (0 ... Int(Int32.max)).contains(page) else { return false }
            (needsImage, bytes) = (false, 1 ... DocumentLimits.maximumInputBytes)
        case let .text(format, lockdown):
            guard Self.accepts(format, lockdown) else { return false }
            (needsImage, bytes) = (false, 1 ... DocumentTextPolicy.maximumInputBytes)
        case let .native(kind): (needsImage, bytes) = (false, 1 ... (kind == .contact ? DocumentLimits.maximumContactBytes : DocumentLimits.maximumInputBytes))
        case .recognize: (needsImage, bytes) = (true, 0 ... 0)
        case let .liftSubject(point):
            guard point.map({ (0 ... 1).contains($0.x) && (0 ... 1).contains($0.y) }) ?? true,
                  let image, DocumentLimits.validDimensions(width: image.width, height: image.height, maximumSide: DocumentLimits.maximumSubjectSide) else { return false }
            (needsImage, bytes) = (true, 1 ... DocumentLimits.maximumColorSpaceBytes)
        }
        guard bytes.contains(count), (image != nil) == needsImage else { return false }
        return image.map { DocumentLimits.validDimensions(width: $0.width, height: $0.height) } ?? true
    }

    private static func accepts(_ format: DocumentTextFormat, _ lockdown: DocumentMarkdownLockdown?) -> Bool {
        if let lockdown { return (format == .inlineMarkdown || format == .streamingMarkdown) && lockdown.isValid }
        return format.isInlineMarkdown || format == .preparedMarkdown || (format.isSanitized && format != .sanitizedMarkdown)
    }
}
