import Testing
import PreviewRanges

@Test func previewDeletionIntersections() throws {
    let edit = try #require(PreviewDeletion(3..<7, utf16Count: 10))
    let marks = [0..<3, 7..<10, 4..<6, 1..<5, 5..<9, 1..<9, 8..<8]
    #expect(marks.map(edit.remap) == [0..<3, 3..<6, nil, 1..<3, 3..<5, 1..<5, nil])
    #expect(PreviewDeletion(2..<20, utf16Count: 5)?.removed == 2..<5)
    #expect(PreviewDeletion(5..<20, utf16Count: 5) == nil)
}

@Test func rtlLinkAfterComposedEmoji() throws {
    let linkStart = "A👩🏽‍💻".utf16.count
    let end = linkStart + "שלום".utf16.count
    let edit = try #require(PreviewDeletion(1..<linkStart, utf16Count: end))
    #expect(edit.remap(linkStart..<end) == 1..<5)
}
