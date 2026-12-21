
struct CaptionWord: Codable, Equatable {
    var text: String
    var start: Double
    var end: Double

    init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

struct CaptionsPhrase: Equatable {
    let words: Range<Int>
    let start: Double
    let end: Double

    init(words: Range<Int>, start: Double, end: Double) {
        self.words = words
        self.start = start
        self.end = end
    }
}
