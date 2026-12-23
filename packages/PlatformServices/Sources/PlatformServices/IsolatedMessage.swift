import Foundation

public struct IsolatedAttachments: Equatable {
    public static let maximumCount = 8
    public var files: [FileHandle]
    public var surfaces: [AnyObject]

    public init(files: [FileHandle] = [], surfaces: [AnyObject] = []) {
        self.files = files
        self.surfaces = surfaces
    }

    public var isEmpty: Bool { files.isEmpty && surfaces.isEmpty }

    public static func == (left: Self, right: Self) -> Bool {
        left.files.map(ObjectIdentifier.init) == right.files.map(ObjectIdentifier.init) && left.surfaces.map(ObjectIdentifier.init) == right.surfaces.map(ObjectIdentifier.init)
    }
}

public struct IsolatedMessage: Equatable {
    public var data: Data
    public var attachments: IsolatedAttachments

    public init(_ data: Data, attachments: IsolatedAttachments = IsolatedAttachments()) {
        self.data = data
        self.attachments = attachments
    }
}

public struct IsolatedAttachmentCount {
    public static let none = IsolatedAttachmentCount()
    let files: Int
    let surfaces: ClosedRange<Int>

    public init(files: Int = 0, surfaces: Int = 0) { self.init(files: files, surfaces: surfaces ... surfaces) }

    public init(files: Int = 0, surfaces: ClosedRange<Int>) {
        precondition(files >= 0 && surfaces.lowerBound >= 0 && files + surfaces.upperBound <= IsolatedAttachments.maximumCount)
        self.files = files
        self.surfaces = surfaces
    }

    var isNone: Bool { files == 0 && surfaces == 0 ... 0 }

    func matches(_ attachments: IsolatedAttachments) -> Bool { attachments.files.count == files && surfaces.contains(attachments.surfaces.count) }
}
