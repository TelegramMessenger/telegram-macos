import Testing
import PreviewRanges

private func edit(_ text: inout String, _ backToFront: [(range: Range<Int>, text: String)]) -> PreviewEdits? {
    var units = Array(text.utf16)
    defer { text = String(decoding: units, as: UTF16.self) }
    return PreviewEdits(backToFront: backToFront, in: &units)
}

struct PreviewRangesTests {
    @Test func previewDeletionIntersections() throws {
        var text = "0123456789"
        let edit = try #require(PreviewEdits.remove([3..<7], from: &text))
        let marks = [0..<3, 7..<10, 4..<6, 1..<5, 5..<9, 1..<9, 8..<8]
        #expect(marks.map(edit.remap) == [0..<3, 3..<6, nil, 1..<3, 3..<5, 1..<5, nil])
        text = "01234"
        #expect(PreviewEdits.remove([5..<20], from: &text) == nil)
        #expect(PreviewEdits.remove([2..<20], from: &text)?.ranges == [2..<5])
    }

    @Test func rtlLinkAfterComposedEmoji() throws {
        var text = "A👩🏽‍💻שלום"
        let end = text.utf16.count
        let linkStart = end - "שלום".utf16.count
        let edit = try #require(PreviewEdits.remove([1..<linkStart], from: &text))
        #expect(text == "Aשלום")
        #expect(edit.remap(linkStart..<end) == 1..<5)
        #expect(edit.remap(linkStart..<(end + 1)) == 1..<5)
    }

    @Test func previewDeletionClipsMarksToSourceBounds() throws {
        var text = "0123456789"
        let edit = try #require(PreviewEdits.remove([3..<7], from: &text))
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
        let edit = try #require(PreviewEdits.remove([prefix.utf16.count..<link.lowerBound], from: &text))
        #expect(text.utf16.elementsEqual((prefix + "שלום").utf16))
        #expect(edit.remap(link) == prefix.utf16.count..<text.utf16.count)
    }

    @Test func overflowingLengthsAreClippedBeforeEditing() throws {
        var text = "AB😀"
        let tail = PreviewEdits.offsets(location: 2, length: .max)
        let edit = try #require(PreviewEdits.remove([tail], from: &text))
        #expect(text == "AB")
        #expect(edit.ranges == [2..<4])
        #expect(edit.remap(PreviewEdits.offsets(location: 1, length: .max)) == 1..<2)
        #expect(edit.remap(PreviewEdits.offsets(location: -1, length: 2)) == 0..<1)
    }

    @Test func invalidLengthsAndMissingLocationsLeaveTextUnchanged() {
        var text = "AB"
        for (location, length) in [(1, Int.min), (1, 0), (Int.max, 1)] {
            let range = PreviewEdits.offsets(location: location, length: length)
            #expect(PreviewEdits.remove([range], from: &text) == nil)
            #expect(text == "AB")
        }
    }

    @Test func previewDeletionRejectsSplitSurrogates() {
        var text = "A😀B"
        for range in [1..<2, 2..<3] {
            #expect(PreviewEdits.remove([range], from: &text) == nil)
            #expect(text == "A😀B")
        }
    }

    @Test func splitSurrogatesDoNotKeepOtherRanges() {
        var text = "A😀B😀"
        #expect(PreviewEdits.remove([0..<1, 1..<2, 3..<4, 5..<9], from: &text)?.ranges == [0..<1, 3..<4])
        #expect(text == "😀😀")
    }

    @Test func replacementsShareOnePass() throws {
        var text = "one two three"
        let edits = try #require(edit(&text, [(8..<13, "3"), (4..<7, ""), (0..<3, "first")]))
        #expect(text == "first  3")
        #expect(edits.indices == [2, 1, 0])
        #expect(edits.ranges.map(edits.original) == ["one", "two", "three"])
        #expect([0..<3, 0..<13, 3..<8, 5..<9, 9..<10, 4..<7].map(edits.remap) == [0..<5, 0..<8, 5..<7, 6..<8, nil, nil])
        #expect(edits.remaining(0..<13) == [5..<6, 6..<7])
        #expect(edits.remaining(2..<9) == [5..<6, 6..<7])
        #expect(edits.remaining(8..<13).isEmpty)
    }

    @Test func replacementsAreCutToTheFreeText() throws {
        var text = "abcdef"
        let edits = try #require(edit(&text, [(7..<9, "x"), (3..<9, "X"), (2..<5, "YZ"), (2..<3, "y"), (1..<1, "w"), (-4..<1, ""), (-4 ..< -2, "z")]))
        #expect(edits.indices == [5, 2, 1])
        #expect(edits.ranges == [0..<1, 2..<3, 3..<6])
        #expect(text == "bYZX")
    }

    @Test func piecesLieOutsideTheCuts() {
        let cuts = [2..<4, 4..<5, 8..<9]
        #expect([0..<10, 2..<5, 3..<8, 5..<8, 9..<12].map { PreviewEdits.pieces(of: $0, outside: cuts) }
            == [[0..<2, 5..<8, 9..<10], [], [5..<8], [5..<8], [9..<12]])
    }

    @Test func manyReplacementsKeepTheirPlaces() throws {
        let count = 3000
        var text = String(repeating: "ab ", count: count)
        let edits = try #require(edit(&text, (0..<count).reversed().map { ($0 * 3..<$0 * 3 + 2, $0 % 2 == 0 ? "c" : "") }))
        #expect(edits.ranges.count == count)
        #expect(text == String(repeating: "c  ", count: count / 2))
        for index in [0, 1, count / 2, count - 1] {
            let start = index / 2 * 3 + (index % 2 == 0 ? 0 : 2)
            #expect(edits.remap(index * 3..<index * 3 + 2) == (index % 2 == 0 ? start..<start + 1 : nil))
            #expect(edits.remap(index * 3 + 2..<index * 3 + 3) == (index % 2 == 0 ? start + 1..<start + 2 : start..<start + 1))
        }
    }
}
