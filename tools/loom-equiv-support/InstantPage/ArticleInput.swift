import Foundation

struct ArticleInput {
    var title: String? = "Next story"
    var author: String?
    var date: Int32?
    var description: String?
    let url = "https://example.com/story"
    let webpageId = "0:42"
}

enum InstantPageLoomLibrary {
    static func encodeMediaId(_ id: String) -> String { id }
}

struct Attributes {
    struct Font {
        let size: CGFloat
    }
    let font: Font

    init(size: CGFloat) { font = Font(size: size) }
}

struct InstantPageCaption {}

struct InstantPageDocumentBuilder {
    let locale: Locale
    let timeZone: TimeZone
    let topSpacing: CGFloat = 0
    let bottomSpacing: CGFloat = 8
    let leadingInset: CGFloat = 17
    let detailsPath: [(index: Int, initial: Bool)] = []
    let embedDepth = 0
    let embedBarX: CGFloat = 0
    let isCover = false
    let caption = InstantPageCaption()

    func nextBlockId() -> String { "block" }
}
