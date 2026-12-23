import Testing
import PreviewRanges

struct PreviewRangesTests {
    @Test func previewDeletionIntersections() throws {
        let edit = try #require(PreviewDeletion(3..<7, utf16Count: 10))
        let marks = [0..<3, 7..<10, 4..<6, 1..<5, 5..<9, 1..<9, 8..<8]
        #expect(marks.map(edit.remap) == [0..<3, 3..<6, nil, 1..<3, 3..<5, 1..<5, nil])
        #expect(PreviewDeletion(2..<20, utf16Count: 5)?.removed == 2..<5)
        #expect(PreviewDeletion(5..<20, utf16Count: 5) == nil)
    }

    @Test func rtlLinkAfterComposedEmoji() throws {
        var text = "A👩🏽‍💻שלום"
        let end = text.utf16.count
        let linkStart = end - "שלום".utf16.count
        let edit = try #require(PreviewDeletion.remove(1..<linkStart, from: &text))
        #expect(text == "Aשלום")
        #expect(edit.remap(linkStart..<end) == 1..<5)
        #expect(edit.remap(linkStart..<(end + 1)) == 1..<5)
    }

    @Test func previewDeletionClipsMarksToSourceBounds() throws {
        let edit = try #require(PreviewDeletion(3..<7, utf16Count: 10))
        #expect(edit.remap(-2..<2) == 0..<2)
        #expect(edit.remap(8..<12) == 4..<6)
        #expect(edit.remap(-2..<12) == 0..<6)
        #expect(edit.remap(-2..<0) == nil)
        #expect(edit.remap(10..<12) == nil)
    }

    @Test(arguments: ["\u{304}", "\u{1D167}"])
    func removingExcessMarkPreservesBaseAndLink(_ mark: String) throws {
        let prefix = "A\u{300}\u{301}\u{302}\u{303}"
        var text = prefix + mark + "שלום"
        let link = (prefix.utf16.count + mark.utf16.count)..<text.utf16.count
        let edit = try #require(PreviewDeletion.remove(prefix.utf16.count..<link.lowerBound, from: &text))
        #expect(text.utf16.elementsEqual((prefix + "שלום").utf16))
        #expect(edit.remap(link) == prefix.utf16.count..<text.utf16.count)
    }

    @Test func overflowingLengthsAreClippedBeforeEditing() throws {
        var text = "AB😀"
        let tail = PreviewDeletion.offsets(location: 2, length: .max)
        let edit = try #require(PreviewDeletion.remove(tail, from: &text))
        #expect(text == "AB")
        #expect(edit.removed == 2..<4)
        #expect(edit.remap(PreviewDeletion.offsets(location: 1, length: .max)) == 1..<2)
        #expect(edit.remap(PreviewDeletion.offsets(location: -1, length: 2)) == 0..<1)
    }

    @Test func invalidLengthsAndMissingLocationsLeaveTextUnchanged() {
        var text = "AB"
        for (location, length) in [(1, Int.min), (1, 0), (Int.max, 1)] {
            let range = PreviewDeletion.offsets(location: location, length: length)
            #expect(PreviewDeletion.remove(range, from: &text) == nil)
            #expect(text == "AB")
        }
    }

    @Test func previewDeletionRejectsSplitSurrogates() {
        var text = "A😀B"
        for range in [1..<2, 2..<3] {
            #expect(PreviewDeletion.remove(range, from: &text) == nil)
            #expect(text == "A😀B")
        }
    }
}
