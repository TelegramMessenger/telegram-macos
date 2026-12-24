
package struct CaptionWord: Codable, Equatable {
    package var text: String
    package var start: Double
    package var end: Double

    package init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

package struct CaptionsPhrase: Equatable {
    package let words: Range<Int>
    package let start: Double
    package let end: Double

    package init(words: Range<Int>, start: Double, end: Double) {
        self.words = words
        self.start = start
        self.end = end
    }
}
